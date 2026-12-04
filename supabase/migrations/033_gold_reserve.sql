begin;

create table casino_private.gold_settings (
 singleton boolean primary key default true check (singleton),
 owner_id uuid references casino_private.players(id),
 live boolean not null default false,
 fee_percent integer not null default 0 check (fee_percent in (0,2,3,5))
);
insert into casino_private.gold_settings(owner_id)
select (select id from casino_private.players where admin and active
 order by (lower(display_name) like '%maddox%') desc,id limit 1);

create table casino_private.gold_sessions (
 player_id uuid references casino_private.players(id),
 preview boolean,
 revision integer not null default 0,
 test_balance bigint not null default 200000 check (test_balance>=0),
 total_fees bigint not null default 0,
 stake integer not null default 0,
 fee integer not null default 0,
 payout integer not null default 0,
 phase text not null default 'ready' check (phase in ('ready','bonus','complete')),
 prize text not null default 'none',
 board jsonb not null default '{}',
 pending jsonb not null default '[]',
 respins integer not null default 0,
 primary key(player_id,preview)
);
alter table casino_private.gold_settings enable row level security;
alter table casino_private.gold_sessions enable row level security;

-- Draws 0–199 enter the bonus. Exactly 69% of a wager is returned through base prizes.
create function casino_private.gold_outcome(draw int) returns text
language sql immutable strict set search_path='' as $$
 select case when draw=0 then 'grand' when draw<6 then 'major' when draw<46 then 'minor'
 when draw<200 then 'bonus' when draw<1900 then '1' when draw<2700 then '2'
 when draw<3200 then '4' when draw<3400 then '8' else 'none' end
$$;
create function casino_private.gold_jackpot(prize text) returns int
language sql immutable strict set search_path='' as $$
 select case prize when 'grand' then 250 when 'major' then 50 when 'minor' then 15 else 0 end
$$;

create function casino_private.gold_is_owner(uid uuid) returns boolean
language sql stable set search_path='' as $$
 select exists(select 1 from casino_private.players p cross join casino_private.gold_settings s
  where p.id=uid and p.active and p.admin and (s.owner_id=p.id or
    (s.owner_id is null and (select count(*) from casino_private.players where active and admin)=1)))
$$;

create function public.fc_gold_status() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=casino_private.member();
begin
 return (select jsonb_build_object('owner',casino_private.gold_is_owner(uid),'live',s.live,
  'resume',exists(select 1 from casino_private.gold_sessions g
   where g.player_id=uid and not g.preview and g.phase='bonus'),'fee',s.fee_percent)
  from casino_private.gold_settings s where singleton);
end $$;

create function public.fc_gold_config(p_live boolean default null,p_fee integer default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.member();
begin
 if not casino_private.gold_is_owner(uid) then raise exception 'Owner access required';end if;
 if p_live is not null or p_fee is not null then
  update casino_private.gold_settings set owner_id=uid,live=coalesce(p_live,live),
   fee_percent=coalesce(p_fee,fee_percent) where singleton;
 end if;
 return public.fc_gold_status()||jsonb_build_object(
  'total', (select coalesce(sum(total_fees),0)/200.0 from casino_private.gold_sessions where not preview),
  'players', (select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'fees',g.total_fees/200.0)
   order by g.total_fees desc,p.display_name),'[]'::jsonb)
   from casino_private.gold_sessions g join casino_private.players p on p.id=g.player_id
   where not g.preview and g.total_fees>0));
end $$;

create function public.fc_gold_state(p_preview boolean) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=casino_private.member(); s casino_private.gold_settings; g casino_private.gold_sessions;
begin
 if p_preview is null then raise exception 'Choose a game mode';end if;
 select * into strict s from casino_private.gold_settings where singleton;
 select * into g from casino_private.gold_sessions where player_id=uid and preview=p_preview;
 if (p_preview and not casino_private.gold_is_owner(uid)) or
  (not p_preview and not s.live and coalesce(g.phase,'ready')<>'bonus') then raise exception 'Room unavailable';end if;
 return jsonb_build_object('revision',coalesce(g.revision,0),'phase',coalesce(g.phase,'ready'),
  'board',coalesce(g.board,'{}'),'respins',coalesce(g.respins,0),'bet',coalesce(g.stake,0)/200.0,
  'last_fee',coalesce(g.fee,0)/200.0,'fee_percent',s.fee_percent,'live',s.live,
  'payout',case when g.phase='complete' then g.payout/200.0 else 0 end,
  'prize',case when g.phase='complete' then g.prize end,
  'balance',case when p_preview then coalesce(g.test_balance,200000)/200.0
   else (select balance_half_chips/200.0 from casino_private.players where id=uid) end);
end $$;

create function public.fc_gold_move(p_preview boolean,p_revision integer,p_wager_cents integer default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 uid uuid:=casino_private.member(); s casino_private.gold_settings; g casino_private.gold_sessions;
 positions integer[]:=array(select generate_series(0,14)); starting int[]:=array[2,5,10,5,2,20];
 i int; j int; swap int; slot int; amount int; total int; count_coins int; remainder int;
 cost int; plan_item jsonb; credit int:=0;
begin
 if p_preview is null or p_revision is null or p_revision<0 then raise exception 'Invalid game action';end if;
 select * into strict s from casino_private.gold_settings where singleton for share;
 if p_preview and not casino_private.gold_is_owner(uid) then raise exception 'Room unavailable';end if;
 if not p_preview and not s.live and not (p_wager_cents is null and exists(
  select 1 from casino_private.gold_sessions where player_id=uid and not preview and phase='bonus'))
 then raise exception 'Room unavailable';end if;

 insert into casino_private.gold_sessions(player_id,preview) values(uid,p_preview) on conflict do nothing;
 select * into strict g from casino_private.gold_sessions where player_id=uid and preview=p_preview for update;
 if p_revision<g.revision then return public.fc_gold_state(p_preview);end if;
 if p_revision<>g.revision then raise exception 'Refresh the game and try again';end if;

 if p_wager_cents is not null then
  if g.phase='bonus' then raise exception 'Finish your bonus first';end if;
  if p_wager_cents not in (50,100,300,500) then raise exception 'Invalid wager';end if;
  g.stake:=2*p_wager_cents;
  g.fee:=g.stake*s.fee_percent/100;
  cost:=g.stake+g.fee;
  if p_preview then
   if g.test_balance<cost then raise exception 'Insufficient test chips';end if;
   g.test_balance:=g.test_balance-cost;
  else
   update casino_private.players set balance_half_chips=balance_half_chips-cost where id=uid and active
    and balance_half_chips>=cost;
   if not found then raise exception 'Insufficient play chips';end if;
   g.total_fees:=g.total_fees+g.fee;
  end if;

  g.prize:=casino_private.gold_outcome(casino_private.bounded(10000));
  g.board:='{}';g.pending:='[]';g.respins:=0;g.phase:='complete';g.payout:=0;
  if g.prize in ('1','2','4','8') then
   g.payout:=g.stake*g.prize::integer;
   credit:=g.payout;
  elsif g.prize<>'none' then
   g.phase:='bonus';g.respins:=3;
   for i in reverse 15..2 loop
    j:=1+casino_private.bounded(i);
    swap:=positions[i];positions[i]:=positions[j];positions[j]:=swap;
   end loop;
   for i in 1..6 loop
    g.board:=g.board||jsonb_build_object(positions[i]::text,g.stake*starting[i]/10);
   end loop;
   -- Coin values average seven times the wager. A Grand always fills all 15 positions.
   total:=g.stake*(5+4*casino_private.bounded(2));
   count_coins:=case when g.prize='grand' then 9 else 1+casino_private.bounded(8) end;
   remainder:=total-g.stake*44/10;
   for i in 1..count_coins loop
    amount:=remainder/(count_coins-i+1);
    remainder:=remainder-amount;
    g.pending:=g.pending||jsonb_build_array(jsonb_build_object('position',positions[i+6],'units',amount));
   end loop;
   g.payout:=total+g.stake*casino_private.gold_jackpot(g.prize);
  end if;
 else
  if g.phase<>'bonus' then raise exception 'No bonus respins remaining';end if;
  if jsonb_array_length(g.pending)>0 and (g.respins=1 or casino_private.bounded(100)<55) then
   plan_item:=g.pending->0;
   slot:=(plan_item->>'position')::integer;
   g.board:=g.board||jsonb_build_object(slot::text,(plan_item->>'units')::int);
   g.pending:=g.pending-0;
   g.respins:=3;
  else
   g.respins:=g.respins-1;
  end if;
  if g.respins=0 or (g.prize='grand' and jsonb_array_length(g.pending)=0) then
   g.phase:='complete';g.respins:=0;credit:=g.payout;
  end if;
 end if;

 if credit>0 then
  if p_preview then g.test_balance:=g.test_balance+credit;
  else update casino_private.players set balance_half_chips=balance_half_chips+credit where id=uid;end if;
 end if;
 update casino_private.gold_sessions set revision=g.revision+1,test_balance=g.test_balance,total_fees=g.total_fees,
  stake=g.stake,fee=g.fee,payout=g.payout,phase=g.phase,prize=g.prize,board=g.board,pending=g.pending,respins=g.respins
 where player_id=uid and preview=p_preview;
 -- A paused room can close immediately after the last pending payout, so return that receipt once.
 if not p_preview and not s.live and g.phase='complete' then
  return jsonb_build_object('revision',g.revision+1,'phase',g.phase,'board',g.board,'respins',0,
   'bet',g.stake/200.0,'last_fee',g.fee/200.0,'fee_percent',s.fee_percent,'live',false,
   'payout',g.payout/200.0,'prize',g.prize,
   'balance',(select balance_half_chips/200.0 from casino_private.players where id=uid));
 end if;
 return public.fc_gold_state(p_preview);
end $$;

revoke all on function casino_private.gold_outcome(int),casino_private.gold_jackpot(text),casino_private.gold_is_owner(uuid) from public,anon,authenticated;
revoke all on function public.fc_gold_status(),public.fc_gold_config(boolean,int),public.fc_gold_state(boolean),public.fc_gold_move(boolean,int,int) from public,anon;
grant execute on function public.fc_gold_status(),public.fc_gold_config(boolean,int),public.fc_gold_state(boolean),public.fc_gold_move(boolean,int,int) to authenticated;
commit;
