alter table casino_private.results
 add column wager_units bigint,
 add column payout_units bigint;
create index fc_results_ended on casino_private.results(ended desc);

create table casino_private.play_chip_cashouts (
 request_id uuid primary key,
 player_id uuid not null references casino_private.players(id),
 units bigint not null check (units>0),
 created_at timestamptz not null default clock_timestamp()
);
alter table casino_private.play_chip_cashouts enable row level security;
create index fc_cashouts_created on casino_private.play_chip_cashouts(created_at desc);

create function public.fc_cash_out_chips(request_id uuid) returns numeric
language plpgsql security definer set search_path='' as $$
declare
 uid uuid:=casino_private.member();
 balance bigint;
begin
 if request_id is null then raise exception 'Request ID required';end if;
 select balance_half_chips into strict balance from casino_private.players where id=uid for update;
 select units into balance from casino_private.play_chip_cashouts c where c.request_id=$1 and c.player_id=uid;
 if found then return balance/2.0;end if;
 if exists(select 1 from casino_private.seats where player_id=uid) then raise exception 'Leave your table before clearing your chips';end if;
 select balance_half_chips into strict balance from casino_private.players where id=uid;
 if balance=0 then return 0;end if;
 update casino_private.players set balance_half_chips=0 where id=uid;
 insert into casino_private.play_chip_cashouts(request_id,player_id,units) values($1,uid,balance);
 return balance/2.0;
end $$;
revoke all on function public.fc_cash_out_chips(uuid) from public,anon;
grant execute on function public.fc_cash_out_chips(uuid) to authenticated;

create function public.fc_chip_activity(page_no integer default 0) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from casino_private.players where id=auth.uid() and active and admin) then raise exception 'Administrator access required';end if;
 if page_no is null or page_no<0 or page_no>10000 then raise exception 'Invalid history page';end if;
 return (
  select coalesce(jsonb_agg(to_jsonb(activity) order by at desc,event_id desc),'[]'::jsonb) from (
   select * from (
    select c.created_at as at,c.request_id::text as event_id,p.display_name as player,'cash_out' as kind,
           null::text as game,null::text as table_name,c.units/2.0 as chips,null::numeric as wager,null::numeric as net
    from casino_private.play_chip_cashouts c join casino_private.players p on p.id=c.player_id
    where c.created_at>=now()-interval '7 days'
    union all
    select x.ended,x.room_id::text||':'||x.round_no||':'||x.player_id,p.display_name,'round',
           r.game,r.name,x.payout_units/2.0,x.wager_units/2.0,x.net_units/2.0
    from casino_private.results x join casino_private.players p on p.id=x.player_id
    join casino_private.rooms r on r.id=x.room_id
    where x.ended>=now()-interval '7 days'
   ) events order by at desc,event_id desc limit 51 offset page_no*50
  ) activity
 );
end $$;
revoke all on function public.fc_chip_activity(integer) from public,anon;
grant execute on function public.fc_chip_activity(integer) to authenticated;

create or replace function casino_private.advance(rid uuid) returns void language plpgsql set search_path='' as $$
declare r casino_private.rooms; s casino_private.seats; next_player uuid; pocket text; d int; p int; gross bigint; stake bigint; h jsonb; totalbet bigint; net bigint; is_natural boolean; cap_enabled boolean;
begin
 select * into strict r from casino_private.rooms where id=rid for update;
 if r.status<>'open' then return;end if;
 if r.phase='betting' and clock_timestamp()>=r.deadline then
 if not exists(select from casino_private.seats where room_id=rid and wager>0) then
 update casino_private.rooms set phase='waiting',round_no=greatest(round_no-1,0),deadline=null where id=rid;return;end if;
 if r.game='blackjack' then
 if cardinality(r.shoe)<greatest(78,((r.config->>'capacity')::int+1)*16) then update casino_private.rooms set shoe=casino_private.shuffle((r.config->>'decks')::int) where id=rid;end if;
 for s in select * from casino_private.seats where room_id=rid and wager>0 order by joined,player_id loop
 update casino_private.seats set cards=array[casino_private.draw(rid),casino_private.draw(rid)],action='playing' where room_id=rid and player_id=s.player_id;end loop;
 r.dealer:=array[casino_private.draw(rid),casino_private.draw(rid)];
 for s in select * from casino_private.seats where room_id=rid and insurance>0 loop
 if r.dealer[1]%13<>0 then perform casino_private.credit(rid,s.player_id,s.insurance);update casino_private.seats set insurance=0 where room_id=rid and player_id=s.player_id;end if;
 end loop;
 update casino_private.rooms set dealer=r.dealer,phase='playing',turn_id=null where id=rid;
 if casino_private.score(r.dealer)=21 then update casino_private.seats set action='stand' where room_id=rid and wager>0;
 else update casino_private.seats set action='stand' where room_id=rid and casino_private.score(cards)=21;end if;
 else
 p:=casino_private.bounded(case when (r.config->>'american')::bool then 38 else 37 end);
 pocket:=case when p=37 then '00' else p::text end;
 end if;
 elsif r.phase='playing' then
 if r.turn_id is not null and clock_timestamp()>=r.deadline then update casino_private.seats set action='stand' where room_id=rid and player_id=r.turn_id and action='playing';end if;
 else return;end if;
 if r.game='blackjack' then
 for s in select * from casino_private.seats where room_id=rid and wager>0 order by joined,player_id loop
 if s.action<>'playing' and jsonb_array_length(s.hands)=1 and s.hands->0 ? 'pending' then
 update casino_private.seats set hands=jsonb_build_array(jsonb_build_object('score',casino_private.score(s.cards),'stake',s.wager)),cards=array[(s.hands->0->>'pending')::int,casino_private.draw(rid)],wager=(s.hands->0->>'stake')::int,action=case when (s.hands->0->>'pending')::int%13=0 then 'stand' else 'playing' end where room_id=rid and player_id=s.player_id;
 end if;end loop;
 select player_id into next_player from casino_private.seats where room_id=rid and action='playing' order by joined,player_id limit 1;
 if next_player is not null then
 if r.turn_id is distinct from next_player or r.phase='betting' then update casino_private.rooms set turn_id=next_player,deadline=clock_timestamp()+make_interval(secs=>(r.config->>'seconds')::int) where id=rid;end if;return;end if;
 while casino_private.score(r.dealer)<17 or ((r.config->>'soft17')::bool and casino_private.score(r.dealer)=17 and casino_private.score(r.dealer,true)=7) loop r.dealer:=array_append(r.dealer,casino_private.draw(rid));end loop;
 d:=casino_private.score(r.dealer);
 end if;
 select session_win_cap into strict cap_enabled from casino_private.club where singleton;
 for s in select * from casino_private.seats where room_id=rid and wager>0 loop
 totalbet:=s.wager*2;gross:=0;
 if r.game='roulette' then
 select coalesce(sum((b.value)::int*2*w.gross),0) into gross from jsonb_each_text(s.bets)b join casino_private.roulette_bets w on w.label=b.key and w.american=(r.config->>'american')::bool where pocket=any(w.pockets);
 else
 is_natural:=s.hands='[]' and cardinality(s.cards)=2 and casino_private.score(s.cards)=21;
 for h in select value from jsonb_array_elements(s.hands||jsonb_build_array(jsonb_build_object('score',casino_private.score(s.cards),'stake',s.wager))) loop
 p:=(h->>'score')::int;stake:=(h->>'stake')::int*2;
 gross:=gross+case when s.action='surrender' then stake/2 when d=21 and cardinality(r.dealer)=2 then case when is_natural then stake else 0 end when is_natural then stake*5/2 when p>21 then 0 when d>21 or p>d then stake*2 when p=d then stake else 0 end;
 end loop;
 if jsonb_array_length(s.hands)>0 then totalbet:=totalbet+(s.hands->0->>'stake')::int*2;end if;
 end if;
 if s.insurance>0 then totalbet:=totalbet+s.insurance;
 if cardinality(r.dealer)=2 and casino_private.score(r.dealer)=21 then gross:=gross+3*s.insurance;end if;end if;
 net:=gross-totalbet;
 if cap_enabled and net>0 then
  net:=least(net,greatest(0,60-s.session_net_units));
 end if;
 perform casino_private.credit(rid,s.player_id,totalbet+net);
 insert into casino_private.results(room_id,round_no,player_id,net_units,detail,ended,wager_units,payout_units)
 values(rid,r.round_no,s.player_id,net,coalesce(pocket,'Dealer '||d),now(),totalbet,totalbet+net);
 update casino_private.seats set session_net_units=session_net_units+net,
 action=case when net>0 then 'won' when net=0 and gross>totalbet then 'win capped' when net=0 then 'push' else 'lost' end where room_id=rid and player_id=s.player_id;
 end loop;
 update casino_private.rooms set phase='settled',round_no=r.round_no,dealer=r.dealer,result=coalesce(pocket,'Dealer '||d),turn_id=null,deadline=null where id=rid;
 if (r.config->>'rounds')::int>0 and r.round_no>=(r.config->>'rounds')::int then
 insert into casino_private.rankings select rid,player_id,tournament_units,dense_rank() over(order by tournament_units desc) from casino_private.seats where room_id=rid;
 update casino_private.rooms set status='finished' where id=rid;end if;
end $$;

