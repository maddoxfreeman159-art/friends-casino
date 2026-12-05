begin;
create table casino_private.neon_drop_room (
 singleton boolean primary key default true check(singleton),
 revision integer not null default 0,
 phase text not null default 'waiting' check(phase in ('waiting','dropping','settled')),
 wager integer not null default 50 check(wager in (50,100,200,500)),
 pot integer not null default 0,
 landing integer,
 seed integer,
 began_at timestamptz,
 ends_at timestamptz
);
insert into casino_private.neon_drop_room default values;

create table casino_private.neon_drop_seats (
 seat integer primary key check(seat between 1 and 8),
 player_id uuid not null unique references casino_private.players(id),
 name text not null,
 joined_at timestamptz not null default clock_timestamp()
);

create table casino_private.neon_drop_wallets (
 player_id uuid primary key references casino_private.players(id),
 balance integer not null default 10000 check(balance>=0)
);

alter table casino_private.neon_drop_room enable row level security;
alter table casino_private.neon_drop_seats enable row level security;
alter table casino_private.neon_drop_wallets enable row level security;

-- Use at least eight labeled pockets and repeat each name equally often.
create function casino_private.neon_drop_slot_count(players integer) returns integer
language sql immutable strict set search_path='' as $$
 select case when players between 2 and 8 then ((8+players-1)/players)*players else 8 end
$$;

create function casino_private.neon_drop_settle() returns void
language plpgsql set search_path='' as $$
declare r casino_private.neon_drop_room; winner uuid; players int;
begin
 if not exists(select 1 from casino_private.neon_drop_room where singleton and phase='dropping' and ends_at<=clock_timestamp())
 then return;end if;
 select * into strict r from casino_private.neon_drop_room where singleton for update;
 if r.phase<>'dropping' or r.ends_at>clock_timestamp() then return;end if;
 select count(*) into players from casino_private.neon_drop_seats;
 select player_id into strict winner from (
  select player_id,row_number() over(order by seat)-1 as slot from casino_private.neon_drop_seats
 ) s where s.slot=r.landing%players;
 update casino_private.neon_drop_wallets set balance=balance+r.pot where player_id=winner;
 if not found then raise exception 'Winner wallet missing';end if;
 update casino_private.neon_drop_room set phase='settled',revision=revision+1 where singleton;
end $$;

create function public.fc_neon_drop_state() returns jsonb
language plpgsql security definer set search_path='' as $$
declare member_id uuid:=casino_private.member(); r casino_private.neon_drop_room; seats jsonb;
begin
 if not casino_private.poker_can_test(member_id) then raise exception 'Room unavailable';end if;
 perform casino_private.neon_drop_settle();
 select * into strict r from casino_private.neon_drop_room where singleton;
 select coalesce(jsonb_agg(jsonb_build_object('seat',seat,'name',name,'mine',player_id=member_id) order by seat),'[]'::jsonb)
 into seats from casino_private.neon_drop_seats
 where r.phase<>'waiting' or joined_at>=clock_timestamp()-interval '5 minutes';
 return jsonb_build_object('rev',r.revision,'phase',r.phase,'entry',r.wager,'pot',r.pot,
  'slot_count',casino_private.neon_drop_slot_count(jsonb_array_length(seats)),'seats',seats,
  'landing',r.landing,'seed',r.seed,'began_at',r.began_at,'ends_at',r.ends_at,'server_time',clock_timestamp(),
  'balance',coalesce((select balance from casino_private.neon_drop_wallets where player_id=member_id),10000));
end $$;

create function public.fc_neon_drop_action(p_cmd text,p_rev integer,p_entry integer default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare member_id uuid:=casino_private.member(); r casino_private.neon_drop_room; choice int; players int; p record;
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
   update casino_private.neon_drop_room set wager=p_entry,revision=revision+1 where singleton;
  end if;
 elsif p_cmd='join' and r.phase='waiting' then
  if p_entry is distinct from r.wager then raise exception 'Review the new buy-in';end if;
  delete from casino_private.neon_drop_seats where joined_at<clock_timestamp()-interval '5 minutes';
  if not exists(select 1 from casino_private.neon_drop_seats where player_id=member_id) then
   select i into choice from generate_series(1,8)i
   where not exists(select 1 from casino_private.neon_drop_seats where seat=i) order by i limit 1;
   if choice is null then raise exception 'All eight seats are taken';end if;
   insert into casino_private.neon_drop_seats(seat,player_id,name)
   select choice,id,display_name from casino_private.players where id=member_id;
   update casino_private.neon_drop_room set revision=revision+1 where singleton;
  end if;
 elsif p_cmd='leave' and r.phase='waiting' then
  delete from casino_private.neon_drop_seats where player_id=member_id;
  if found then update casino_private.neon_drop_room set revision=revision+1 where singleton;end if;
 elsif p_cmd='start' and r.phase='waiting' then
  if p_entry is distinct from r.wager then raise exception 'Review the new buy-in';end if;
  delete from casino_private.neon_drop_seats s where joined_at<clock_timestamp()-interval '5 minutes' or not exists(
   select 1 from casino_private.players p where p.id=s.player_id and p.active and casino_private.poker_can_test(p.id));
  if not exists(select 1 from casino_private.neon_drop_seats where player_id=member_id) then raise exception 'Take a seat first';end if;
  select count(*) into players from casino_private.neon_drop_seats;
  if players<2 then raise exception 'Two players are needed to drop';end if;
  for p in select player_id from casino_private.neon_drop_seats order by player_id loop
   insert into casino_private.neon_drop_wallets(player_id) values(p.player_id) on conflict do nothing;
   update casino_private.neon_drop_wallets set balance=balance-r.wager where player_id=p.player_id and balance>=r.wager;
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
end $$;

select cron.schedule('fc-neon-drop-payout','5 seconds','select casino_private.neon_drop_settle()');
revoke all on function casino_private.neon_drop_slot_count(integer),casino_private.neon_drop_settle() from public,anon,authenticated;
revoke all on function public.fc_neon_drop_state(),public.fc_neon_drop_action(text,integer,integer) from public,anon;
grant execute on function public.fc_neon_drop_state(),public.fc_neon_drop_action(text,integer,integer) to authenticated;
commit;
