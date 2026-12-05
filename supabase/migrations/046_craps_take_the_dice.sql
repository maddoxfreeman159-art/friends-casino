-- Seated preview players can claim an open shooter's spot for themselves.
CREATE OR REPLACE FUNCTION public.fc_craps_action(p_cmd text, p_rev integer, p_kind text DEFAULT NULL::text, p_value integer DEFAULT NULL::integer, p_point_seconds integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=casino_private.member(); r casino_private.craps_room; my_seat integer; choice integer;
 staked integer; delta integer; owner boolean:=casino_private.gold_is_owner(uid);
begin
 if not casino_private.poker_can_test(uid) then raise exception 'Room unavailable';end if;
 perform casino_private.craps_advance();
 select * into strict r from casino_private.craps_room where singleton for update;
 if p_rev is distinct from r.revision and p_cmd is distinct from 'join' then return public.fc_craps_state();end if;
 select seat into my_seat from casino_private.craps_seats where player_id=uid;
 case p_cmd
 when 'join' then
  if my_seat is not null then return public.fc_craps_state();end if;
  select i into choice from generate_series(1,8) i where not exists(select 1 from casino_private.craps_seats s where s.seat=i) order by i limit 1;
  if choice is null then raise exception 'The table is full';end if;
  insert into casino_private.craps_seats values(choice,uid);
  insert into casino_private.craps_wallets(player_id) values(uid) on conflict do nothing;
 when 'leave' then
  if my_seat is null then return public.fc_craps_state();end if;
  if exists(select 1 from casino_private.craps_bets where player_id=uid) then raise exception 'You have chips on the table';end if;
  if my_seat=r.shooter then
   if r.phase='rolling' or exists(select 1 from casino_private.craps_bets) then raise exception 'Finish shooting before leaving your seat';end if;
   update casino_private.craps_room set phase='open',point=null,shooter=null,deadline=null where singleton;
  end if;
  delete from casino_private.craps_seats where player_id=uid;
 when 'pick', 'take' then
  if p_cmd='take' then
   if r.phase<>'open' then raise exception 'There is already a shooter';end if;
   if my_seat is null then raise exception 'Take a seat first';end if;
   choice:=my_seat;
  else
   if not owner then raise exception 'The host picks the shooter';end if;
   if not (r.phase='open' or (r.phase='betting' and r.point is null and not exists(select 1 from casino_private.craps_bets))) then
    raise exception 'Finish the current round before picking';
   end if;
   choice:=p_value;
  end if;
  if not exists(select 1 from casino_private.craps_seats s join casino_private.players p on p.id=s.player_id
    where s.seat=choice and p.active and casino_private.poker_can_test(p.id)) then raise exception 'Choose a seated player';end if;
  update casino_private.craps_room set point=null,shooter=choice,phase='betting',
   deadline=clock_timestamp()+make_interval(secs=>r.comeout_seconds) where singleton;
 when 'settings' then
  if not owner then raise exception 'Owner access required';end if;
  if p_value is null or p_value not between 10 and 60 or p_point_seconds is null or p_point_seconds not between 10 and 60
   then raise exception 'Choose 10 to 60 seconds for each timer';end if;
  update casino_private.craps_room set comeout_seconds=p_value,point_seconds=p_point_seconds where singleton;
 when 'bet', 'clear' then
  if my_seat is null then raise exception 'Take a seat first';end if;
  if r.phase<>'betting' or clock_timestamp()>=r.deadline then raise exception 'Bets are locked';end if;
  if p_kind is null or p_kind not in ('pass','dont','six','eight') then raise exception 'Choose a listed bet';end if;
  if p_kind in ('pass','dont') and r.point is not null then raise exception 'Line bets are available on the come-out roll';end if;
  select coalesce((select amount from casino_private.craps_bets where player_id=uid and kind=p_kind),0) into staked;
  if p_cmd='clear' then
   if staked=0 then return public.fc_craps_state();end if;
   update casino_private.craps_wallets set balance=balance+staked where player_id=uid;
   delete from casino_private.craps_bets where player_id=uid and kind=p_kind;
  else
   if p_value is null or (case when p_kind in ('six','eight') then p_value not in (60,120,300,600)
    else p_value not in (50,100,200,500) end) then raise exception 'Choose a listed chip';end if;
   delta:=p_value;
   if staked+delta>3000 then raise exception 'Maximum 30 play chips per spot';end if;
   update casino_private.craps_wallets set balance=balance-delta where player_id=uid and balance>=delta;
   if not found then raise exception 'You need more test chips';end if;
   insert into casino_private.craps_bets values(uid,p_kind,staked+delta)
   on conflict(player_id,kind) do update set amount=excluded.amount;
  end if;
 when 'roll' then
  if r.phase<>'betting' or clock_timestamp()<r.deadline then raise exception 'Wait for betting to close';end if;
  if my_seat is null or my_seat is distinct from r.shooter then raise exception 'Only the current shooter can roll';end if;
  perform casino_private.craps_begin();return public.fc_craps_state();
 else raise exception 'Unknown table action';
 end case;
 update casino_private.craps_room set revision=revision+1 where singleton;
 return public.fc_craps_state();
end $function$;
