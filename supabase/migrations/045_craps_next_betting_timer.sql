-- Use PostgreSQL's named-argument notation for the next betting window.
create or replace function casino_private.craps_advance() returns void
language plpgsql set search_path='' as $$
declare r casino_private.craps_room; wager record; total integer; next_point integer; call_text text;
 next_shooter integer; now_at timestamptz:=clock_timestamp();
begin
 if not exists(select 1 from casino_private.craps_room where singleton and
    ((phase='rolling' and deadline<=now_at) or
     (phase='betting' and deadline+interval '20 seconds'<=now_at and exists(select 1 from casino_private.craps_bets))))
 then return;end if;
 select * into strict r from casino_private.craps_room where singleton for update;
 if r.phase='betting' and r.deadline+interval '20 seconds'<=now_at and exists(select 1 from casino_private.craps_bets) then
  perform casino_private.craps_begin();return;
 end if;
 if r.phase<>'rolling' or r.deadline>now_at then return;end if;
 total:=r.one+r.two;
 next_point:=r.point;
 next_shooter:=r.shooter;
 update casino_private.craps_wallets w set last_net=0 where exists(
  select 1 from casino_private.craps_seats s where s.player_id=w.player_id);
 for wager in select b.*,casino_private.craps_outcome(b.kind,r.point,total) as result from casino_private.craps_bets b loop
  case wager.result
   when 'w' then
    update casino_private.craps_wallets set balance=balance+2*wager.amount,last_net=last_net+wager.amount where player_id=wager.player_id;
   when 'l' then
    update casino_private.craps_wallets set last_net=last_net-wager.amount where player_id=wager.player_id;
   when 'p' then
    update casino_private.craps_wallets set balance=balance+wager.amount where player_id=wager.player_id;
   when 'k' then
    update casino_private.craps_wallets set balance=balance+wager.amount*7/6,last_net=last_net+wager.amount*7/6 where player_id=wager.player_id;
   else continue;
  end case;
  if wager.result<>'k' then delete from casino_private.craps_bets where player_id=wager.player_id and kind=wager.kind;end if;
 end loop;
 if r.point is null and total in (4,5,6,8,9,10) then
  next_point:=total; call_text:='Point is '||total;
 elsif r.point is not null and total=7 then
  next_point:=null; next_shooter:=null; call_text:='Seven out · Pick the next shooter';
 elsif r.point=total then
  next_point:=null; call_text:='Point made · New come-out roll';
 elsif r.point is null and total in (2,3,12) then
  call_text:='Craps · '||total;
 elsif r.point is null then
  call_text:='Natural · '||total;
 else
  call_text:='Rolled '||total||' · Point remains '||r.point;
 end if;
 update casino_private.craps_room set point=next_point,shooter=next_shooter,
  phase=case when next_shooter is null then 'open' else 'betting' end,
  deadline=case when next_shooter is not null then clock_timestamp()+make_interval(secs=>case
   when next_point is null then r.comeout_seconds else r.point_seconds end) end,
  began_at=null,last_one=r.one,last_two=r.two,last_call=call_text,one=null,two=null,revision=revision+1
 where singleton;
end $$;
