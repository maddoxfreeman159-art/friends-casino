begin;
create table casino_private.poker_tables (
 game text primary key check(game in ('holdem','draw')),
 entry int not null default 50 check(entry in (50,100,200,500)),
 phase text not null default 'waiting',
 hand int not null default 0,
 street int not null default 0,
 dealer int not null default 0,
 turn int,
 deadline timestamptz,
 goal int not null default 0,
 raises int not null default 0,
 prize int not null default 0,
 funded_entry int not null default 0,
 winner int,
 board int[] not null default '{}',
 deck int[] not null default '{}',
 rev int not null default 0
);
insert into casino_private.poker_tables(game) values ('holdem'),('draw');
create table casino_private.poker_seats (
 game text references casino_private.poker_tables(game),
 seat int check(seat between 1 and 5),
 uid uuid references casino_private.players(id),
 cards int[] not null default '{}',
 stack int not null default 0 check(stack>=0),
 bet int not null default 0,
 invested int not null default 0,
 folded boolean not null default false,
 acted boolean not null default false,
 award int not null default 0,
 primary key(game,seat),
 unique(game,uid)
);
create table casino_private.poker_test_wallets (
 game text references casino_private.poker_tables(game),
 uid uuid references casino_private.players(id),
 balance int not null default 10000 check(balance>=0),
 primary key(game,uid)
);
alter table casino_private.poker_tables enable row level security;
alter table casino_private.poker_seats enable row level security;
alter table casino_private.poker_test_wallets enable row level security;

create function casino_private.poker_five(p_cards int[]) returns int
language plpgsql immutable strict set search_path='' as $$
declare ordered int[]; counts int[]; flush boolean; straight int; category int; kickers int[]; points int; i int;
begin
 select array_agg(r order by n desc,r desc),array_agg(n order by n desc,r desc)
 into ordered,counts from (
  select case when c%13=0 then 14 else c%13+1 end r,count(*)::int n
  from unnest(p_cards)c group by 1
 ) t;
 select count(distinct c/13)=1 into flush from unnest(p_cards)c;
 straight:=case when ordered=array[14,5,4,3,2] then 5
  when cardinality(ordered)=5 and ordered[1]-ordered[5]=4 then ordered[1] else 0 end;
 category:=case when flush and straight>0 then 8 when counts[1]=4 then 7
  when counts[1]=3 and counts[2]=2 then 6 when flush then 5 when straight>0 then 4
  when counts[1]=3 then 3 when counts[1]=2 and counts[2]=2 then 2 when counts[1]=2 then 1 else 0 end;
 kickers:=case when category in (4,8) then array[straight] else ordered end;
 points:=category;
 for i in 1..5 loop points:=points*15+coalesce(kickers[i],0);end loop;
 return points;
end $$;

create function casino_private.poker_rank(p_cards int[]) returns int
language sql immutable strict set search_path='' as $$
 select max(casino_private.poker_five(array[p_cards[a],p_cards[b],p_cards[c],p_cards[d],p_cards[e]]))
 from generate_subscripts(p_cards,1)a
 cross join lateral generate_series(a+1,cardinality(p_cards))b
 cross join lateral generate_series(b+1,cardinality(p_cards))c
 cross join lateral generate_series(c+1,cardinality(p_cards))d
 cross join lateral generate_series(d+1,cardinality(p_cards))e
$$;

create function casino_private.poker_can_test(uid uuid) returns boolean
language sql stable set search_path='' as $$
 select casino_private.gold_is_owner(uid) or exists(
 select 1 from casino_private.showdown_settings where singleton and preview_guest=uid)
$$;

create function casino_private.poker_next_seat(g text,after_seat int,only_stacked boolean) returns int
language sql stable set search_path='' as $$
 select seat from casino_private.poker_seats where game=g and (not only_stacked or stack>0)
 order by (seat+5-after_seat-1)%5 limit 1
$$;

create function casino_private.poker_new_holdem(g text) returns void
language plpgsql set search_path='' as $$
declare t casino_private.poker_tables; d int[]:=casino_private.shuffle(1); p casino_private.poker_seats;
 button int; sb int; bb int; blind int; amount int; n int; cursor_pos int:=1;
begin
 select * into strict t from casino_private.poker_tables where game=g;
 select count(*) into n from casino_private.poker_seats where game=g and stack>0;
 button:=casino_private.poker_next_seat(g,t.dealer,true);
 sb:=case when n=2 then button else casino_private.poker_next_seat(g,button,true) end;
 bb:=casino_private.poker_next_seat(g,sb,true);
 blind:=20*(1+((t.hand)/3));
 for p in select * from casino_private.poker_seats where game=g order by seat loop
  amount:=least(p.stack,case p.seat when sb then blind/2 when bb then blind else 0 end);
  update casino_private.poker_seats set cards=case when p.stack>0 then d[cursor_pos:cursor_pos+1] else '{}' end,
   stack=stack-amount,bet=amount,invested=amount,folded=(p.stack=0),acted=false,award=0 where game=g and seat=p.seat;
  if p.stack>0 then cursor_pos:=cursor_pos+2;end if;
 end loop;
 update casino_private.poker_tables set phase='betting',hand=hand+1,street=0,dealer=button,turn=bb,
  deadline=null,goal=blind,raises=0,board='{}',deck=d[cursor_pos:],rev=rev+1 where game=g;
end $$;

create function casino_private.poker_settle(g text) returns void
language plpgsql set search_path='' as $$
declare t casino_private.poker_tables; p record; tier int; previous int:=0; amount int; n int; chosen int; winners int[]; k int;
begin
 select * into strict t from casino_private.poker_tables where game=g;
 if g='draw' then
  select array_agg(seat order by seat) into winners from (
   select seat,rank() over(order by casino_private.poker_rank(cards) desc) as finish
   from casino_private.poker_seats where game=g
  ) ranked where finish=1;
  n:=cardinality(winners);
  for k in 1..n loop
   update casino_private.poker_seats set award=t.prize/n+case when k<=t.prize%n then 1 else 0 end
   where game=g and seat=winners[k];
  end loop;
  update casino_private.poker_test_wallets w set balance=w.balance+s.award
  from casino_private.poker_seats s where s.game=g and w.game=g and w.uid=s.uid;
  update casino_private.poker_tables set phase='settled',turn=null,deadline=null,deck='{}',
   winner=case when n=1 then winners[1] end,rev=rev+1 where game=g;
  return;
 end if;

 for tier in select distinct invested from casino_private.poker_seats where game=g and invested>0 order by invested loop
  select (tier-previous)*count(*) into amount from casino_private.poker_seats where game=g and invested>=tier;
  select array_agg(seat order by seat) into winners from (
   select s.seat,rank() over(order by casino_private.poker_rank(s.cards||t.board) desc) as finish
   from casino_private.poker_seats s where s.game=g and not s.folded and s.invested>=tier
  ) ranked where finish=1;
  -- Uncalled chips are returned to the only contributor at their level.
  if winners is null then
   select array_agg(seat order by seat) into winners from casino_private.poker_seats where game=g and invested>=tier;
  end if;
  n:=cardinality(winners);
  for k in 1..n loop
   update casino_private.poker_seats set award=award+amount/n+case when k<=amount%n then 1 else 0 end
   where game=g and seat=winners[k];
  end loop;
  previous:=tier;
 end loop;
 update casino_private.poker_seats set stack=stack+award where game=g;
 select count(*),min(seat) into n,chosen from casino_private.poker_seats where game=g and stack>0;
 if n=1 then
  update casino_private.poker_test_wallets w set balance=balance+t.prize
  from casino_private.poker_seats s where s.game=g and s.seat=chosen and w.game=g and w.uid=s.uid;
 end if;
 update casino_private.poker_tables set phase=case when n=1 then 'settled' else 'hand_result' end,
  turn=null,deadline=null,deck='{}',winner=case when n=1 then chosen end,rev=rev+1 where game=g;
end $$;

-- Advance streets and resolve bot actions while holding the table lock.
create function casino_private.poker_advance(g text,after_seat int) returns void
language plpgsql set search_path='' as $$
declare t casino_private.poker_tables; p casino_private.poker_seats; anchor int:=after_seat;
 n int; able int; due int; chips int; take_cards int;
begin
 loop
  select * into strict t from casino_private.poker_tables where game=g;
  if t.phase='drawing' then
   select * into p from casino_private.poker_seats where game=g and not acted order by seat limit 1;
   if not found then perform casino_private.poker_settle(g);return;end if;
   if p.uid is not null then
    update casino_private.poker_tables set turn=p.seat,deadline=clock_timestamp()+interval '25 seconds',rev=rev+1 where game=g;
    return;
   end if;
   update casino_private.poker_seats set cards=p.cards[1:3]||t.deck[1:2],acted=true where game=g and seat=p.seat;
   update casino_private.poker_tables set deck=deck[3:] where game=g;
   continue;
  end if;
  if t.phase<>'betting' then return;end if;
  select count(*) filter(where not folded),count(*) filter(where not folded and stack>0)
   into n,able from casino_private.poker_seats where game=g;
  if n=1 then perform casino_private.poker_settle(g);return;end if;
  select * into p from casino_private.poker_seats where game=g and not folded and stack>0
   and (bet<t.goal or (able>1 and not acted))
   order by (seat+5-anchor-1)%5 limit 1;
  if found then
   if p.uid is not null then
    update casino_private.poker_tables set turn=p.seat,deadline=clock_timestamp()+interval '25 seconds',rev=rev+1 where game=g;
    return;
   end if;
   due:=greatest(0,t.goal-p.bet);
   chips:=least(due,p.stack);
   -- Practice bots check or call small bets and can fold to larger bets.
   if due>0 and due*3>p.stack and casino_private.bounded(3)=0 then
    update casino_private.poker_seats set folded=true,acted=true where game=g and seat=p.seat;
   else
    update casino_private.poker_seats set stack=stack-chips,bet=bet+chips,invested=invested+chips,acted=true where game=g and seat=p.seat;
   end if;
   anchor:=p.seat;
  else
   if t.street=3 then perform casino_private.poker_settle(g);return;end if;
   take_cards:=case when t.street=0 then 3 else 1 end;
   update casino_private.poker_tables set street=street+1,goal=0,raises=0,
    board=board||deck[2:take_cards+1],deck=deck[take_cards+2:],rev=rev+1 where game=g;
   update casino_private.poker_seats set bet=0,acted=false where game=g;
   anchor:=t.dealer;
  end if;
 end loop;
end $$;

create function public.fc_poker_preview() returns boolean
language sql stable security definer set search_path='' as $$
 select casino_private.poker_can_test(casino_private.member())
$$;

create function public.fc_poker_state(p_game text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare viewer uuid:=casino_private.member(); t casino_private.poker_tables;
begin
 if not casino_private.poker_can_test(viewer) then raise exception 'Room unavailable';end if;
 select * into t from casino_private.poker_tables where game=p_game;
 if not found then raise exception 'Room unavailable';end if;
 return jsonb_build_object('game',t.game,'phase',t.phase,'rev',t.rev,'hand',t.hand,'street',t.street,
  'entry',t.entry,'funded_entry',t.funded_entry,'prize',t.prize,'winner',t.winner,
  'turn',t.turn,'deadline',t.deadline,'board',t.board,'goal',t.goal,'raises',t.raises,
  'raise_size',20*(1+greatest(t.hand-1,0)/3)*case when t.street>=2 then 2 else 1 end,
  'balance',coalesce((select w.balance from casino_private.poker_test_wallets w where w.uid=viewer and w.game=p_game),10000),
  'pot',(select coalesce(sum(invested),0) from casino_private.poker_seats where game=p_game),
  'seats',(select coalesce(jsonb_agg(jsonb_build_object('seat',s.seat,'name',coalesce(p.display_name,'Practice bot '||s.seat),
   'mine',coalesce(s.uid=viewer,false),'stack',s.stack,'bet',s.bet,'folded',s.folded,'award',s.award,
   'count',cardinality(s.cards),'cards',case when s.uid=viewer or
    (t.phase in ('settled','hand_result') and not s.folded and (p_game='draw' or cardinality(t.board)=5)) then s.cards end,
   'rank',case when not s.folded and t.phase in ('settled','hand_result') and (p_game='draw' or cardinality(t.board)=5)
    then casino_private.poker_rank(s.cards||t.board)/759375 end
  ) order by s.seat),'[]') from casino_private.poker_seats s left join casino_private.players p on p.id=s.uid where s.game=p_game));
end $$;

create function public.fc_poker_action(p_game text,p_cmd text,p_rev int,p_choice int default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=casino_private.member(); t casino_private.poker_tables; own casino_private.poker_seats; p casino_private.poker_seats;
 n int; pos int:=1; i int; pick int; cost int; increase int; d int[]; new_cards int[];
begin
 if not casino_private.poker_can_test(actor) then raise exception 'Room unavailable';end if;
 select * into t from casino_private.poker_tables where game=p_game for update;
 if not found then raise exception 'Room unavailable';end if;
 if t.rev is distinct from p_rev then return public.fc_poker_state(p_game);end if;
 select * into own from casino_private.poker_seats where game=p_game and uid=actor;
 if t.phase='waiting' and p_cmd='entry' then
  if not casino_private.gold_is_owner(actor) or p_choice is null or p_choice not in (50,100,200,500) then raise exception 'Invalid owner buy-in';end if;
  if t.entry<>p_choice then
   delete from casino_private.poker_seats where game=p_game;
   update casino_private.poker_tables set entry=p_choice,rev=rev+1 where game=p_game;
  end if;
 elsif t.phase='waiting' and p_cmd='join' and own.seat is null then
  if p_choice is distinct from t.entry then raise exception 'Review the current buy-in';end if;
  select x into pick from generate_series(1,5)x where not exists(select 1 from casino_private.poker_seats where game=p_game and seat=x) limit 1;
  if pick is null then raise exception 'All seats are taken';end if;
  insert into casino_private.poker_seats(game,seat,uid) values(p_game,pick,actor);
  update casino_private.poker_tables set rev=rev+1 where game=p_game;
 elsif t.phase='waiting' and p_cmd='leave' then
  delete from casino_private.poker_seats where game=p_game and uid=actor;
  update casino_private.poker_tables set rev=rev+1 where game=p_game;
 elsif t.phase='waiting' and p_cmd='start' and own.seat is not null then
  if p_choice is distinct from t.entry then raise exception 'Review the current buy-in';end if;
  for p in select * from casino_private.poker_seats where game=p_game order by seat loop
   insert into casino_private.poker_test_wallets(game,uid) values(p_game,p.uid) on conflict do nothing;
   update casino_private.poker_test_wallets set balance=balance-t.entry where game=p_game and uid=p.uid and balance>=t.entry;
   if not found then raise exception 'A player needs more test chips';end if;
  end loop;
  select count(*) into n from casino_private.poker_seats where game=p_game;
  if n<4 then
   insert into casino_private.poker_seats(game,seat) select p_game,x from generate_series(1,5)x
   where not exists(select 1 from casino_private.poker_seats where game=p_game and seat=x) order by x limit 4-n;
  end if;
  update casino_private.poker_tables set prize=t.entry*greatest(n,4),funded_entry=t.entry,rev=rev+1 where game=p_game;
  if p_game='holdem' then
   update casino_private.poker_seats set stack=200 where game=p_game;
   perform casino_private.poker_new_holdem(p_game);
   perform casino_private.poker_advance(p_game,(select turn from casino_private.poker_tables where game=p_game));
  else
   d:=casino_private.shuffle(1);
   for p in select * from casino_private.poker_seats where game=p_game order by seat loop
    update casino_private.poker_seats set cards=d[pos:pos+4] where game=p_game and seat=p.seat;
    pos:=pos+5;
   end loop;
   update casino_private.poker_tables set phase='drawing',hand=1,deck=d[pos:] where game=p_game;
   perform casino_private.poker_advance(p_game,0);
  end if;
 elsif t.phase='drawing' and p_cmd='draw' and own.seat=t.turn and t.deadline>clock_timestamp() then
  if p_choice is null or p_choice not between 0 and 31 or bit_count(p_choice::bit(5))>3 then raise exception 'Choose up to three cards';end if;
  d:=t.deck;new_cards:=own.cards;
  for i in 1..5 loop
   if (p_choice & (1<<(i-1)))<>0 then new_cards[i]:=d[1];d:=d[2:];end if;
  end loop;
  update casino_private.poker_seats set cards=new_cards,acted=true where game=p_game and seat=own.seat;
  update casino_private.poker_tables set deck=d where game=p_game;
  perform casino_private.poker_advance(p_game,own.seat);
 elsif t.phase='betting' and own.seat=t.turn and t.deadline>clock_timestamp() and p_cmd in ('call','raise','fold') then
  cost:=least(own.stack,greatest(0,t.goal-own.bet));
  if p_cmd='fold' then
   update casino_private.poker_seats set folded=true,acted=true where game=p_game and seat=own.seat;
  else
   if p_cmd='raise' then
    increase:=20*(1+greatest(t.hand-1,0)/3)*case when t.street>=2 then 2 else 1 end;
    if t.raises>=4 or own.stack<cost+increase or not exists(
     select 1 from casino_private.poker_seats where game=p_game and seat<>own.seat and not folded and stack>0)
    then raise exception 'Raise unavailable';end if;
    cost:=cost+increase;
    update casino_private.poker_tables set raises=raises+1,goal=goal+increase where game=p_game;
   end if;
   update casino_private.poker_seats set stack=stack-cost,bet=bet+cost,invested=invested+cost,acted=true where game=p_game and seat=own.seat;
  end if;
  perform casino_private.poker_advance(p_game,own.seat);
 elsif t.phase='hand_result' and p_cmd='next' and own.seat is not null then
  perform casino_private.poker_new_holdem(p_game);
  perform casino_private.poker_advance(p_game,(select turn from casino_private.poker_tables where game=p_game));
 elsif t.phase='settled' and p_cmd='reset' and own.seat is not null then
  delete from casino_private.poker_seats where game=p_game;
  update casino_private.poker_tables set phase='waiting',hand=0,street=0,dealer=0,turn=null,goal=0,raises=0,
   prize=0,funded_entry=0,winner=null,board='{}',deck='{}',deadline=null,rev=rev+1 where game=p_game;
 end if;
 return public.fc_poker_state(p_game);
end $$;

create function casino_private.poker_timeouts() returns void
language plpgsql set search_path='' as $$
declare t casino_private.poker_tables;
begin
 for t in select * from casino_private.poker_tables where deadline<=clock_timestamp() for update skip locked loop
  update casino_private.poker_seats set acted=true,folded=(t.phase='betting' and bet<t.goal)
  where game=t.game and seat=t.turn;
  perform casino_private.poker_advance(t.game,t.turn);
 end loop;
end $$;
select cron.schedule('fc-poker-timeouts','5 seconds','select casino_private.poker_timeouts()');

revoke all on function casino_private.poker_five(int[]),casino_private.poker_rank(int[]),
 casino_private.poker_can_test(uuid),casino_private.poker_next_seat(text,int,boolean),casino_private.poker_new_holdem(text),
 casino_private.poker_settle(text),casino_private.poker_advance(text,int),casino_private.poker_timeouts()
 from public,anon,authenticated;
revoke all on function public.fc_poker_preview(),public.fc_poker_state(text),public.fc_poker_action(text,text,int,int) from public,anon;
grant execute on function public.fc_poker_preview(),public.fc_poker_state(text),public.fc_poker_action(text,text,int,int) to authenticated;
commit;
