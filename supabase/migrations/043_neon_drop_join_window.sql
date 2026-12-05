begin;

CREATE OR REPLACE FUNCTION public.fc_neon_drop_action(p_cmd text, p_rev integer, p_entry integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare member_id uuid:=casino_private.member(); r casino_private.neon_drop_room; choice int; players int; wallet_seat record;
begin
 if not casino_private.poker_can_test(member_id) then raise exception 'Room unavailable';end if;
 perform casino_private.neon_drop_settle();
 select * into strict r from casino_private.neon_drop_room where singleton for update;
 if p_rev is distinct from r.revision then return public.fc_neon_drop_state();end if;
 if p_cmd='entry' and r.phase='waiting' then
  if not casino_private.gold_is_owner(member_id) then raise exception 'Owner access required';end if;
  if p_entry is null or p_entry not in (50,100,200,500) then raise exception 'Choose a listed buy-in';end if;
  if p_entry<>r.wager then
   delete from casino_private.neon_drop_seats where seat between 1 and 8;
   update casino_private.neon_drop_room set wager=p_entry,ends_at=null,revision=revision+1 where singleton;
  end if;
 elsif p_cmd='join' and r.phase='waiting' then
  if p_entry is distinct from r.wager then raise exception 'Review the new buy-in';end if;
  delete from casino_private.neon_drop_seats where joined_at<clock_timestamp()-interval '5 minutes';
  if not exists(select 1 from casino_private.neon_drop_seats where player_id=member_id) then
   select count(*) into players from casino_private.neon_drop_seats;
   select i into choice from generate_series(1,8)i
   where not exists(select 1 from casino_private.neon_drop_seats where seat=i) order by i limit 1;
   if choice is null then raise exception 'All eight seats are taken';end if;
   insert into casino_private.neon_drop_seats(seat,player_id,name)
   select choice,id,display_name from casino_private.players where id=member_id;
   update casino_private.neon_drop_room set
    ends_at=case when players=0 or r.ends_at is null then clock_timestamp()+interval '10 seconds' else r.ends_at end,
    revision=revision+1 where singleton;
  end if;
 elsif p_cmd='leave' and r.phase='waiting' then
  delete from casino_private.neon_drop_seats where player_id=member_id;
  if found then
   update casino_private.neon_drop_room set
    ends_at=case when exists(select 1 from casino_private.neon_drop_seats) then ends_at end,
    revision=revision+1 where singleton;
  end if;
 elsif p_cmd='start' and r.phase='waiting' then
  if p_entry is distinct from r.wager then raise exception 'Review the new buy-in';end if;
  delete from casino_private.neon_drop_seats s where joined_at<clock_timestamp()-interval '5 minutes' or not exists(
   select 1 from casino_private.players p where p.id=s.player_id and p.active and casino_private.poker_can_test(p.id));
  if not exists(select 1 from casino_private.neon_drop_seats where player_id=member_id) then raise exception 'Take a seat first';end if;
  if r.ends_at is null or clock_timestamp()<r.ends_at then
   raise exception 'The 10-second join window is still open';
  end if;
  select count(*) into players from casino_private.neon_drop_seats;
  for wallet_seat in select player_id from casino_private.neon_drop_seats order by player_id loop
   insert into casino_private.neon_drop_wallets(player_id) values(wallet_seat.player_id) on conflict do nothing;
   update casino_private.neon_drop_wallets set balance=balance-r.wager where player_id=wallet_seat.player_id and balance>=r.wager;
   if not found then raise exception 'A player needs more test chips';end if;
  end loop;
  update casino_private.neon_drop_room set phase='dropping',pot=r.wager*players,
   landing=casino_private.bounded(casino_private.neon_drop_slot_count(players)),seed=casino_private.bounded(1000000),
   began_at=clock_timestamp(),ends_at=clock_timestamp()+interval '9 seconds',revision=revision+1 where singleton;
 elsif p_cmd='next' and r.phase='settled' and exists(select 1 from casino_private.neon_drop_seats where player_id=member_id) then
  delete from casino_private.neon_drop_seats where seat between 1 and 8;
  update casino_private.neon_drop_room set phase='waiting',pot=0,landing=null,seed=null,
   began_at=null,ends_at=null,revision=revision+1 where singleton;
 end if;
 return public.fc_neon_drop_state();
end $function$;

-- Give a full window to any players already seated when this release goes live.
update casino_private.neon_drop_room set ends_at=clock_timestamp()+interval '10 seconds',revision=revision+1
where singleton and phase='waiting' and ends_at is null and exists (
 select 1 from casino_private.neon_drop_seats where joined_at>=clock_timestamp()-interval '5 minutes'
);

commit;
