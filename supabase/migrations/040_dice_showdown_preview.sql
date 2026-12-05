begin;

create table casino_private.dice_room (
 singleton boolean primary key default true check(singleton),
 revision integer not null default 0,
 phase text not null default 'waiting' check(phase in ('waiting','rolling','tiebreak','settled')),
 entry integer not null default 50 check(entry in (50,100,200,500)),
 pot integer not null default 0,
 round_no integer not null default 0,
 winner integer,
 began_at timestamptz,
 ends_at timestamptz
);
insert into casino_private.dice_room default values;
create table casino_private.dice_seats (
 seat integer primary key check(seat between 1 and 8),
 player_id uuid not null unique references casino_private.players(id),
 name text not null,
 joined_at timestamptz not null default clock_timestamp(),
 competing boolean not null default true,
 die_one integer check(die_one between 1 and 6),
 die_two integer check(die_two between 1 and 6)
);
create table casino_private.dice_test_wallets (
 player_id uuid primary key references casino_private.players(id),
 balance integer not null default 10000 check(balance>=0)
);
alter table casino_private.dice_room enable row level security;
alter table casino_private.dice_seats enable row level security;
alter table casino_private.dice_test_wallets enable row level security;

create function casino_private.dice_roll() returns void
language plpgsql set search_path='' as $$
declare started timestamptz:=clock_timestamp();
begin
 update casino_private.dice_seats
 set die_one=1+casino_private.bounded(6),die_two=1+casino_private.bounded(6)
 where competing;
 update casino_private.dice_room set phase='rolling',round_no=round_no+1,began_at=started,
  ends_at=started+interval '6 seconds',revision=revision+1 where singleton;
end $$;

create function casino_private.dice_advance() returns void
language plpgsql set search_path='' as $$
declare r casino_private.dice_room; high_score integer; leaders integer; winning_seat integer;
begin
 if not exists(select 1 from casino_private.dice_room where singleton and ends_at<=clock_timestamp()) then return;end if;
 select * into strict r from casino_private.dice_room where singleton for update;
 if r.ends_at is null or r.ends_at>clock_timestamp() then return;end if;
 if r.phase='tiebreak' then perform casino_private.dice_roll();return;end if;
 if r.phase<>'rolling' then return;end if;

 select max(die_one+die_two) into strict high_score from casino_private.dice_seats where competing;
 select count(*),min(seat) into leaders,winning_seat from casino_private.dice_seats
 where competing and die_one+die_two=high_score;
 if leaders=1 then
  update casino_private.dice_test_wallets w set balance=w.balance+r.pot
  from casino_private.dice_seats s where s.seat=winning_seat and w.player_id=s.player_id;
  if not found then raise exception 'Winner wallet missing';end if;
  update casino_private.dice_room set phase='settled',winner=winning_seat,ends_at=null,revision=revision+1 where singleton;
 else
  update casino_private.dice_seats set competing=false where competing and die_one+die_two<high_score;
  update casino_private.dice_room set phase='tiebreak',ends_at=clock_timestamp()+interval '4 seconds',revision=revision+1 where singleton;
 end if;
end $$;

create function public.fc_dice_state() returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.member(); r casino_private.dice_room; seats jsonb;
begin
 if not casino_private.poker_can_test(uid) then raise exception 'Room unavailable';end if;
 perform casino_private.dice_advance();
 select * into strict r from casino_private.dice_room where singleton;
 select coalesce(jsonb_agg(jsonb_build_object(
  'seat',seat,'name',name,'mine',player_id=uid,'competing',competing,'one',die_one,'two',die_two
 ) order by seat),'[]'::jsonb) into seats from casino_private.dice_seats
 where r.phase<>'waiting' or joined_at>=clock_timestamp()-interval '5 minutes';
 return jsonb_build_object('rev',r.revision,'phase',r.phase,'entry',r.entry,'pot',r.pot,
  'round',r.round_no,'winner',r.winner,'began_at',r.began_at,'ends_at',r.ends_at,
  'server_time',clock_timestamp(),'seats',seats,
  'balance',coalesce((select balance from casino_private.dice_test_wallets where player_id=uid),10000));
end $$;

create function public.fc_dice_action(p_cmd text,p_rev integer,p_entry integer default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.member(); r casino_private.dice_room; open_seat int; n int; wallet_seat record;
begin
 if not casino_private.poker_can_test(uid) then raise exception 'Room unavailable';end if;
 perform casino_private.dice_advance();
 select * into strict r from casino_private.dice_room where singleton for update;
 if p_rev is distinct from r.revision then return public.fc_dice_state();end if;
 if p_cmd='entry' and r.phase='waiting' then
  if not casino_private.gold_is_owner(uid) then raise exception 'Owner access required';end if;
  if p_entry is null or p_entry not in (50,100,200,500) then raise exception 'Choose a listed buy-in';end if;
  if p_entry<>r.entry then
   delete from casino_private.dice_seats where seat between 1 and 8;
   update casino_private.dice_room set entry=p_entry,revision=revision+1 where singleton;
  end if;
 elsif p_cmd='join' and r.phase='waiting' then
  if p_entry is distinct from r.entry then raise exception 'Review the new buy-in';end if;
  delete from casino_private.dice_seats where joined_at<clock_timestamp()-interval '5 minutes';
  if not exists(select 1 from casino_private.dice_seats where player_id=uid) then
   select i into open_seat from generate_series(1,8)i where not exists(
    select 1 from casino_private.dice_seats where seat=i) order by i limit 1;
   if open_seat is null then raise exception 'All eight seats are taken';end if;
   insert into casino_private.dice_seats(seat,player_id,name)
   select open_seat,id,display_name from casino_private.players where id=uid;
   update casino_private.dice_room set revision=revision+1 where singleton;
  end if;
 elsif p_cmd='leave' and r.phase='waiting' then
  delete from casino_private.dice_seats where player_id=uid;
  if found then update casino_private.dice_room set revision=revision+1 where singleton;end if;
 elsif p_cmd='start' and r.phase='waiting' then
  if p_entry is distinct from r.entry then raise exception 'Review the new buy-in';end if;
  delete from casino_private.dice_seats s where joined_at<clock_timestamp()-interval '5 minutes' or not exists(
   select 1 from casino_private.players p where p.id=s.player_id and p.active and casino_private.poker_can_test(p.id));
  if not exists(select 1 from casino_private.dice_seats where player_id=uid) then raise exception 'Take a seat first';end if;
  select count(*) into n from casino_private.dice_seats;
  if n<2 then raise exception 'Two players are needed to roll';end if;
  for wallet_seat in select player_id from casino_private.dice_seats order by player_id loop
   insert into casino_private.dice_test_wallets(player_id) values(wallet_seat.player_id) on conflict do nothing;
   update casino_private.dice_test_wallets set balance=balance-r.entry
   where player_id=wallet_seat.player_id and balance>=r.entry;
   if not found then raise exception 'A player needs more test chips';end if;
  end loop;
  update casino_private.dice_room set pot=r.entry*n where singleton;
  perform casino_private.dice_roll();
 elsif p_cmd='next' and r.phase='settled' and exists(select 1 from casino_private.dice_seats where player_id=uid) then
  delete from casino_private.dice_seats where seat between 1 and 8;
  update casino_private.dice_room set phase='waiting',pot=0,round_no=0,winner=null,began_at=null,ends_at=null,revision=revision+1
  where singleton;
 end if;
 return public.fc_dice_state();
end $$;

select cron.schedule('fc-dice-showdown-payout','5 seconds','select casino_private.dice_advance()');
revoke all on function casino_private.dice_roll(),casino_private.dice_advance() from public,anon,authenticated;
revoke all on function public.fc_dice_state(),public.fc_dice_action(text,integer,integer) from public,anon;
grant execute on function public.fc_dice_state(),public.fc_dice_action(text,integer,integer) to authenticated;
commit;
