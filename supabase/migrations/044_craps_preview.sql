begin;

create table casino_private.craps_room (
 singleton boolean primary key default true check(singleton),
 revision integer not null default 0,
 phase text not null default 'open' check(phase in ('open','betting','rolling')),
 shooter integer,
 point integer check(point in (4,5,6,8,9,10)),
 comeout_seconds integer not null default 25 check(comeout_seconds between 10 and 60),
 point_seconds integer not null default 15 check(point_seconds between 10 and 60),
 deadline timestamptz,
 began_at timestamptz,
 one integer check(one between 1 and 6),
 two integer check(two between 1 and 6),
 last_one integer,
 last_two integer,
 last_call text
);
insert into casino_private.craps_room default values;

create table casino_private.craps_seats (
 seat integer primary key check(seat between 1 and 8),
 player_id uuid not null unique references casino_private.players(id)
);
create table casino_private.craps_wallets (
 player_id uuid primary key references casino_private.players(id),
 balance integer not null default 10000 check(balance>=0),
 last_net integer
);
create table casino_private.craps_bets (
 player_id uuid not null references casino_private.craps_seats(player_id),
 kind text not null check(kind in ('pass','dont','six','eight')),
 amount integer not null check(amount between 1 and 3000),
 primary key(player_id,kind)
);
alter table casino_private.craps_room enable row level security;
alter table casino_private.craps_seats enable row level security;
alter table casino_private.craps_wallets enable row level security;
alter table casino_private.craps_bets enable row level security;

-- w = win and release stake; l = lose; p = push; k = win and keep the place bet.
create function casino_private.craps_outcome(kind text, point integer, total integer) returns text
language sql immutable set search_path='' as $$
 select case
  when kind in ('six','eight') then case
   when point is null then null
   when total=7 then 'l'
   when total=case kind when 'six' then 6 else 8 end then 'k'
  end
  when point is null then case
   when total in (7,11) then case kind when 'pass' then 'w' else 'l' end
   when total in (2,3) then case kind when 'dont' then 'w' else 'l' end
   when total=12 then case kind when 'dont' then 'p' else 'l' end
  end
  when total=point then case kind when 'pass' then 'w' else 'l' end
  when total=7 then case kind when 'dont' then 'w' else 'l' end
 end
$$;

-- Called while the room row is locked. A lead-in lets both devices receive the throw.
create function casino_private.craps_begin() returns void
language plpgsql set search_path='' as $$
declare began timestamptz:=clock_timestamp()+interval '2.3 seconds';
begin
 update casino_private.craps_room set phase='rolling',began_at=began,deadline=began+interval '5.5 seconds',
  one=1+casino_private.bounded(6),two=1+casino_private.bounded(6),revision=revision+1 where singleton;
end $$;

create function casino_private.craps_advance() returns void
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
  deadline=case when next_shooter is not null then clock_timestamp()+make_interval(secs=case
   when next_point is null then r.comeout_seconds else r.point_seconds end) end,
  began_at=null,last_one=r.one,last_two=r.two,last_call=call_text,one=null,two=null,revision=revision+1
 where singleton;
end $$;

create function public.fc_craps_state() returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.member(); r casino_private.craps_room; snapshot record; wallet casino_private.craps_wallets;
begin
 if not casino_private.poker_can_test(uid) then raise exception 'Room unavailable';end if;
 perform casino_private.craps_advance();
 -- One snapshot reads the phase and its related seats and wagers together.
 select room as room_data, (select coalesce(jsonb_agg(jsonb_build_object(
  'seat',s.seat,'name',p.display_name,'mine',s.player_id=uid,'eligible',p.active and casino_private.poker_can_test(p.id)
 ) order by s.seat),'[]'::jsonb) from casino_private.craps_seats s join casino_private.players p on p.id=s.player_id) as seats,
 (select coalesce(jsonb_object_agg(b.kind,b.amount),'{}'::jsonb) from casino_private.craps_bets b where b.player_id=uid) as bets,
 (select w from casino_private.craps_wallets w where w.player_id=uid) as wallet_data,
 exists(select 1 from casino_private.craps_bets) as has_bets
 into strict snapshot from casino_private.craps_room room where room.singleton;
 r:=snapshot.room_data;
 wallet:=snapshot.wallet_data;
 return jsonb_build_object('rev',r.revision,'phase',r.phase,'shooter',r.shooter,'point',r.point,
  'deadline',r.deadline,'began_at',r.began_at,'one',r.one,'two',r.two,'last_one',r.last_one,'last_two',r.last_two,
  'last_call',r.last_call,'balance',coalesce(wallet.balance,10000),'last_net',wallet.last_net,
  'seats',snapshot.seats,'bets',snapshot.bets,'has_bets',snapshot.has_bets,'owner',casino_private.gold_is_owner(uid),'comeout_seconds',r.comeout_seconds,
  'point_seconds',r.point_seconds,'server_time',clock_timestamp());
end $$;

create function public.fc_craps_action(p_cmd text,p_rev integer,p_kind text default null,p_value integer default null,p_point_seconds integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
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
 when 'pick' then
  if not owner then raise exception 'The host picks the shooter';end if;
  if not (r.phase='open' or (r.phase='betting' and r.point is null and not exists(select 1 from casino_private.craps_bets))) then
   raise exception 'Finish the current round before picking';
  end if;
  if not exists(select 1 from casino_private.craps_seats s join casino_private.players p on p.id=s.player_id
    where s.seat=p_value and p.active and casino_private.poker_can_test(p.id)) then raise exception 'Choose a seated player';end if;
  update casino_private.craps_room set point=null,shooter=p_value,phase='betting',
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
end $$;

revoke all on function casino_private.craps_outcome(text,integer,integer),casino_private.craps_begin(),casino_private.craps_advance()
 from public,anon,authenticated;
revoke all on function public.fc_craps_state(),public.fc_craps_action(text,integer,text,integer,integer) from public,anon;
grant execute on function public.fc_craps_state(),public.fc_craps_action(text,integer,text,integer,integer) to authenticated;
select cron.schedule('fc-craps-preview','5 seconds','select casino_private.craps_advance()');

commit;
