begin;

create table casino_private.showdown_settings (
 singleton boolean primary key default true check (singleton),
 preview_guest uuid references casino_private.players(id),
 live boolean not null default false,
 buy_in integer not null default 50 check (buy_in in (50,100,200,500)),
 fee integer not null default 0 check (fee in (0,2,3,5))
);
insert into casino_private.showdown_settings(preview_guest)
select (select id from casino_private.players where active and lower(trim(display_name))='jay' order by id limit 1);

create table casino_private.showdown_rooms (
 preview boolean primary key,
 phase text not null default 'waiting' check (phase in ('waiting','playing','reveal','settled')),
 match_no integer not null default 0,
 hand_no integer not null default 0,
 deadline timestamptz,
 buy_in integer not null default 50,
 pot integer not null default 0,
 fee_units integer not null default 0,
 collected bigint not null default 0,
 finalists integer[] not null default '{}',
 winner integer,
 all_bust boolean not null default false,
 shoe integer[] not null default '{}',
 revision integer not null default 0
);
insert into casino_private.showdown_rooms(preview) values(true),(false);

create table casino_private.showdown_seats (
 preview boolean references casino_private.showdown_rooms(preview),
 seat integer check (seat between 1 and 5),
 player_id uuid references casino_private.players(id),
 seen timestamptz not null default clock_timestamp(),
 cards integer[] not null default '{}',
 contender boolean not null default false,
 done boolean not null default false,
 steps integer not null default 0,
 primary key(preview,seat),
 unique(preview,player_id)
);
create table casino_private.showdown_test_wallets (
 player_id uuid primary key references casino_private.players(id),
 balance bigint not null default 20000 check(balance>=0)
);
alter table casino_private.showdown_settings enable row level security;
alter table casino_private.showdown_rooms enable row level security;
alter table casino_private.showdown_seats enable row level security;
alter table casino_private.showdown_test_wallets enable row level security;

-- Natural blackjack outranks a 21 made by hitting. All busts rank the same.
create function casino_private.showdown_rank(cards integer[]) returns integer
language sql immutable set search_path='' as $$
 select case when score>21 then -1 when score=21 and cardinality(cards)=2 then 22 else score end
 from (select casino_private.score(cards) as score) t
$$;

create function casino_private.showdown_can_access(uid uuid,p_preview boolean) returns boolean
language sql stable set search_path='' as $$
 select case when p_preview then coalesce(s.preview_guest=uid,false) or casino_private.gold_is_owner(uid)
  else s.live or exists(select 1 from casino_private.showdown_seats q
   join casino_private.showdown_rooms r using(preview)
   where not q.preview and q.player_id=uid and r.phase<>'waiting')
  end
 from casino_private.showdown_settings s where singleton
$$;

create function casino_private.showdown_deal(p_preview boolean,p_contenders integer[]) returns void
language plpgsql set search_path='' as $$
declare
 deck integer[]:=casino_private.shuffle(6);
 q casino_private.showdown_seats;
 cards integer[];
 pos integer:=1;
begin
 for q in select * from casino_private.showdown_seats where preview=p_preview order by seat loop
  cards:='{}';
  if q.seat=any(p_contenders) then
   cards:=deck[pos:pos+1]; pos:=pos+2;
   if q.player_id is null then
    while casino_private.score(cards)<16 loop
     cards:=array_append(cards,deck[pos]); pos:=pos+1;
    end loop;
   end if;
  end if;
  update casino_private.showdown_seats s
  set cards=showdown_deal.cards,contender=q.seat=any(p_contenders),
   done=(q.player_id is null or casino_private.score(showdown_deal.cards)>=21),steps=0
  where s.preview=p_preview and s.seat=q.seat;
 end loop;
 update casino_private.showdown_rooms set phase='playing',hand_no=hand_no+1,
  deadline=clock_timestamp()+interval '25 seconds',shoe=deck[pos:],revision=revision+1
 where preview=p_preview;
end $$;

create function casino_private.showdown_advance(p_preview boolean) returns void
language plpgsql set search_path='' as $$
declare r casino_private.showdown_rooms; best integer; winners integer[]; payee uuid;
begin
 select * into strict r from casino_private.showdown_rooms where preview=p_preview for update;
 if r.phase='reveal' and r.deadline<=clock_timestamp() then
  perform casino_private.showdown_deal(p_preview,r.finalists);
  return;
 end if;
 if r.phase<>'playing' or (r.deadline>clock_timestamp() and exists(
  select 1 from casino_private.showdown_seats where preview=p_preview and contender and not done)) then return;end if;
 select max(casino_private.showdown_rank(cards)) into best
 from casino_private.showdown_seats where preview=p_preview and contender;
 select array_agg(seat order by seat) into winners from casino_private.showdown_seats
 where preview=p_preview and contender and (best<0 or casino_private.showdown_rank(cards)=best);

 if cardinality(winners)=1 then
  select player_id into payee from casino_private.showdown_seats where preview=p_preview and seat=winners[1];
  if payee is not null then
   if p_preview then
    update casino_private.showdown_test_wallets set balance=balance+r.pot-r.fee_units where player_id=payee;
   else
    update casino_private.players set balance_half_chips=balance_half_chips+r.pot-r.fee_units where id=payee;
   end if;
  end if;
  update casino_private.showdown_rooms set phase='settled',deadline=null,shoe='{}',winner=winners[1],
   collected=collected+case when p_preview then 0 else r.fee_units end,revision=revision+1
  where preview=p_preview;
 else
  update casino_private.showdown_rooms set phase='reveal',deadline=clock_timestamp()+interval '7 seconds',
   finalists=winners,all_bust=(best<0),revision=revision+1
  where preview=p_preview;
 end if;
end $$;

create function public.fc_showdown_status() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=casino_private.member();
begin
 return (select jsonb_build_object('live',s.live,
 'preview',casino_private.showdown_can_access(uid,true),'owner',casino_private.gold_is_owner(uid),
 'resume',not s.live and casino_private.showdown_can_access(uid,false),'buy_in',s.buy_in,'fee',s.fee)
 from casino_private.showdown_settings s where singleton);
end $$;

create function public.fc_showdown_config(p_live boolean,p_buy_in integer,p_fee integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.member(); previous casino_private.showdown_settings;
begin
 if not casino_private.gold_is_owner(uid) then raise exception 'Owner access required';end if;
 if p_live is null or p_buy_in is null or p_buy_in not in (50,100,200,500) or p_fee is null or p_fee not in (0,2,3,5)
  then raise exception 'Choose a listed buy-in and fee';end if;
 select * into strict previous from casino_private.showdown_settings where singleton for update;
 update casino_private.showdown_settings set live=p_live,buy_in=p_buy_in,fee=p_fee where singleton;
 update casino_private.showdown_rooms set revision=revision+1 where phase='waiting';
 -- Require a new opt-in whenever a waiting player's price or fee changes.
 delete from casino_private.showdown_seats q using casino_private.showdown_rooms r
 where q.preview=r.preview and r.phase='waiting' and
  (p_buy_in<>previous.buy_in or p_fee<>previous.fee or (not q.preview and previous.live and not p_live));
 return public.fc_showdown_status();
end $$;

create function public.fc_showdown_state(p_preview boolean) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=casino_private.member(); r casino_private.showdown_rooms; s casino_private.showdown_settings;
begin
 if p_preview is null or not coalesce(casino_private.showdown_can_access(uid,p_preview),false)
  then raise exception 'Room unavailable';end if;
 select * into strict r from casino_private.showdown_rooms where preview=p_preview;
 select * into strict s from casino_private.showdown_settings where singleton;
 return jsonb_build_object('revision',r.revision,'phase',r.phase,'match',r.match_no,'hand',r.hand_no,
  'deadline',r.deadline,'server_time',clock_timestamp(),'live',s.live,
  'entry',(case when r.phase='waiting' then s.buy_in else r.buy_in end)/100.0,
  'fee_percent',case when r.phase='waiting' then s.fee end,'fee',r.fee_units/200.0,
  'pot',r.pot/200.0,'winner',r.winner,'finalists',case when r.phase='reveal' then r.finalists else '{}'::integer[] end,
  'all_bust',r.phase='reveal' and r.all_bust,
  'balance',case when p_preview then coalesce((select balance from casino_private.showdown_test_wallets where player_id=uid),20000)/200.0
   else (select balance_half_chips/200.0 from casino_private.players where id=uid) end,
  'seats',(select coalesce(jsonb_agg(jsonb_build_object(
   'seat',q.seat,'name',coalesce(p.display_name,'Practice bot '||q.seat),
   'mine',coalesce(q.player_id=uid,false),'bot',q.player_id is null,'contender',q.contender,
   'done',q.done,'step',case when q.player_id=uid then q.steps end,
   'count',cardinality(q.cards),
   'cards',case when q.player_id=uid or r.phase in ('reveal','settled') then q.cards end
  ) order by q.seat),'[]') from casino_private.showdown_seats q
   left join casino_private.players p on p.id=q.player_id where q.preview=p_preview));
end $$;

create function public.fc_showdown_action(p_preview boolean,p_cmd text,p_match integer,p_hand integer,
 p_step integer default null,p_entry integer default null,p_fee integer default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 uid uuid:=casino_private.member(); r casino_private.showdown_rooms; s casino_private.showdown_settings;
 q casino_private.showdown_seats; active_seats integer[]; free_seat integer; n integer; stake integer;
 new_cards integer[];
begin
 if p_preview is null or p_cmd is null or p_cmd not in ('join','leave','start','hit','stand','next','tick') then
  raise exception 'Invalid table action';end if;
 -- Always lock settings before the room. A match snapshots its buy-in and fee.
 select * into strict s from casino_private.showdown_settings where singleton for share;
 if not coalesce(casino_private.showdown_can_access(uid,p_preview),false) then raise exception 'Room unavailable';end if;
 select * into strict r from casino_private.showdown_rooms where preview=p_preview for update;
 select * into q from casino_private.showdown_seats where preview=p_preview and player_id=uid;
 if p_match is distinct from r.match_no or p_hand is distinct from r.hand_no then
  return public.fc_showdown_state(p_preview);
 end if;

 if p_cmd='join' and r.phase='waiting' then
  delete from casino_private.showdown_seats where preview=p_preview and seen<clock_timestamp()-interval '5 minutes';
  if p_entry is distinct from s.buy_in or p_fee is distinct from s.fee then raise exception 'Buy-in or fee changed. Review the new settings first.';end if;
  select i into free_seat from generate_series(1,5) i
  where not exists(select 1 from casino_private.showdown_seats e where e.preview=p_preview and e.seat=i)
  order by i limit 1;
  if q.seat is null then
   if free_seat is null then raise exception 'All seats are taken';end if;
   insert into casino_private.showdown_seats(preview,seat,player_id) values(p_preview,free_seat,uid);
  else
   -- A stale seat may have expired just before this request.
   insert into casino_private.showdown_seats(preview,seat,player_id) values(p_preview,q.seat,uid)
   on conflict(preview,seat) do update set seen=clock_timestamp();
  end if;
  update casino_private.showdown_rooms set revision=revision+1 where preview=p_preview;
 elsif p_cmd='leave' and r.phase='waiting' then
  delete from casino_private.showdown_seats where preview=p_preview and player_id=uid;
  update casino_private.showdown_rooms set revision=revision+1 where preview=p_preview;
 elsif p_cmd='start' and r.phase='waiting' and q.seat is not null then
  if not p_preview and not s.live then raise exception 'Room unavailable';end if;
  if p_entry is distinct from s.buy_in or p_fee is distinct from s.fee then raise exception 'Buy-in or fee changed. Review the new settings first.';end if;
  delete from casino_private.showdown_seats e
  where e.preview=p_preview and (e.seen<clock_timestamp()-interval '5 minutes' or not exists(
   select 1 from casino_private.players p where p.id=e.player_id and p.active and
    (not p_preview or casino_private.showdown_can_access(p.id,true))));
  if not exists(select 1 from casino_private.showdown_seats where preview=p_preview and player_id=uid)
   then raise exception 'Take a seat again';end if;
  select count(*) into n from casino_private.showdown_seats where preview=p_preview;
  if n<4 and not p_preview then raise exception 'Four players are needed to start';end if;
  stake:=s.buy_in*2;
  -- Each player consented to the current entry terms when taking their seat.
  for q in select * from casino_private.showdown_seats e where e.preview=p_preview order by e.player_id loop
   if p_preview then
    insert into casino_private.showdown_test_wallets(player_id) values(q.player_id) on conflict do nothing;
    update casino_private.showdown_test_wallets set balance=balance-stake where player_id=q.player_id and balance>=stake;
   else
    update casino_private.players set balance_half_chips=balance_half_chips-stake
    where id=q.player_id and active and balance_half_chips>=stake;
   end if;
   if not found then raise exception 'A seated player does not have enough play chips';end if;
  end loop;
  if p_preview and n<4 then
   insert into casino_private.showdown_seats(preview,seat)
   select true,i from generate_series(1,5) i where not exists(
    select 1 from casino_private.showdown_seats e where e.preview and e.seat=i)
   order by i limit 4-n;
   n:=4;
  end if;
  select array_agg(seat) into active_seats from casino_private.showdown_seats where preview=p_preview;
  update casino_private.showdown_rooms set match_no=match_no+1,hand_no=0,buy_in=s.buy_in,
   pot=stake*n,fee_units=stake*n*s.fee/100,finalists='{}',winner=null,all_bust=false where preview=p_preview;
  perform casino_private.showdown_deal(p_preview,active_seats);
  perform casino_private.showdown_advance(p_preview);
 elsif p_cmd in ('hit','stand') and r.phase='playing' and q.contender and not q.done and p_step=q.steps
  and r.deadline>clock_timestamp() then
  if p_cmd='hit' then
   new_cards:=array_append(q.cards,r.shoe[1]);
   update casino_private.showdown_rooms set shoe=shoe[2:],revision=revision+1 where preview=p_preview;
  else
   new_cards:=q.cards;
   update casino_private.showdown_rooms set revision=revision+1 where preview=p_preview;
  end if;
  update casino_private.showdown_seats set cards=new_cards,
   done=(p_cmd='stand' or casino_private.score(new_cards)>=21),steps=steps+1
  where preview=p_preview and seat=q.seat;
  perform casino_private.showdown_advance(p_preview);
 elsif p_cmd='next' and r.phase='settled' and q.seat is not null then
  if not p_preview and not s.live then raise exception 'Room unavailable';end if;
  delete from casino_private.showdown_seats where preview=p_preview;
  update casino_private.showdown_rooms set phase='waiting',hand_no=0,pot=0,fee_units=0,
   winner=null,finalists='{}',all_bust=false,revision=revision+1 where preview=p_preview;
 elsif p_cmd='tick' then
  perform casino_private.showdown_advance(p_preview);
 end if;
 return public.fc_showdown_state(p_preview);
end $$;

create function casino_private.showdown_timeout() returns void
language plpgsql set search_path='' as $$
declare r record;
begin
 for r in select preview from casino_private.showdown_rooms where deadline<=clock_timestamp() for update skip locked loop
  perform casino_private.showdown_advance(r.preview);
 end loop;
end $$;
select cron.schedule('fc-showdown-timeouts','5 seconds','select casino_private.showdown_timeout()');

revoke all on function casino_private.showdown_rank(integer[]),casino_private.showdown_can_access(uuid,boolean),
 casino_private.showdown_deal(boolean,integer[]),casino_private.showdown_advance(boolean),casino_private.showdown_timeout()
 from public,anon,authenticated;
revoke all on function public.fc_showdown_status(),public.fc_showdown_config(boolean,integer,integer),
 public.fc_showdown_state(boolean),public.fc_showdown_action(boolean,text,integer,integer,integer,integer,integer)
 from public,anon;
grant execute on function public.fc_showdown_status(),public.fc_showdown_config(boolean,integer,integer),
 public.fc_showdown_state(boolean),public.fc_showdown_action(boolean,text,integer,integer,integer,integer,integer)
 to authenticated;
commit;
