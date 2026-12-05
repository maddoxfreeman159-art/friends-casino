begin;

CREATE OR REPLACE FUNCTION casino_private.dice_roll()
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare started timestamptz:=clock_timestamp()+interval '2.5 seconds'; rollers integer;
begin
 update casino_private.dice_seats
 set die_one=1+casino_private.bounded(6),die_two=1+casino_private.bounded(6)
 where competing;
 get diagnostics rollers=row_count;
 update casino_private.dice_room set phase='rolling',round_no=round_no+1,began_at=started,
  ends_at=started+greatest(1,rollers)*interval '5.5 seconds',revision=revision+1 where singleton;
end $function$;

CREATE OR REPLACE FUNCTION public.fc_dice_state()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=casino_private.member(); r casino_private.dice_room; seats jsonb;
begin
 if not casino_private.poker_can_test(uid) then raise exception 'Room unavailable';end if;
 perform casino_private.dice_advance();
 select * into strict r from casino_private.dice_room where singleton;
 select coalesce(jsonb_agg(jsonb_build_object(
  'seat',seat,'name',name,'mine',player_id=uid,'competing',competing,'one',die_one,'two',die_two
 ) order by casino_private.gold_is_owner(player_id) desc, seat),'[]'::jsonb) into seats from casino_private.dice_seats
 where r.phase<>'waiting' or joined_at>=clock_timestamp()-interval '5 minutes';
 return jsonb_build_object('rev',r.revision,'phase',r.phase,'entry',r.entry,'pot',r.pot,
  'round',r.round_no,'winner',r.winner,'began_at',r.began_at,'ends_at',r.ends_at,
  'server_time',clock_timestamp(),'seats',seats,
  'balance',coalesce((select balance from casino_private.dice_test_wallets where player_id=uid),10000));
end $function$;

commit;
