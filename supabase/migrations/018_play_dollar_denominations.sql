begin;
-- Retain every existing play-chip amount at one play dollar per chip.
-- The ledger now uses 200 units per play dollar to support half-cent 3:2 payouts.
lock table casino_private.rooms, casino_private.seats, casino_private.players,
 casino_private.results, casino_private.rankings, casino_private.chip_adjustments,
 casino_private.play_chip_cashouts in access exclusive mode;

update casino_private.players set balance_half_chips=100*balance_half_chips,
 blackjack_fee_remainder=100*blackjack_fee_remainder;
update casino_private.seats set wager=100*wager, insurance=100*insurance,
 tournament_units=100*tournament_units,session_net_units=100*session_net_units,
 blackjack_fee_remainder=100*blackjack_fee_remainder,
 bets=coalesce((select jsonb_object_agg(key,value::numeric*100) from jsonb_each_text(bets)),'{}'::jsonb),
 hands=coalesce((select jsonb_agg(jsonb_set(h,'{stake}',to_jsonb((h->>'stake')::numeric*100)) order by ord)
  from jsonb_array_elements(hands) with ordinality as item(h,ord)),'[]'::jsonb);
update casino_private.results set net_units=100*net_units,wager_units=100*wager_units,
 payout_units=100*payout_units,fee_units=100*fee_units;
update casino_private.rankings set units=100*units;
update casino_private.chip_adjustments set before_units=100*before_units,after_units=100*after_units;
update casino_private.play_chip_cashouts set units=100*units;

create function casino_private.wager_cents(amount text) returns integer
language plpgsql immutable strict set search_path='' as $$
declare cents numeric:=amount::numeric*100;
begin
 if cents<0 or cents>10000000 or cents<>trunc(cents) then
  raise exception 'Enter a play wager in whole cents';
 end if;
 return cents::integer;
end $$;
revoke all on function casino_private.wager_cents(text) from public,anon,authenticated;

create or replace function casino_private.advance(rid uuid) returns void language plpgsql set search_path='' as $$
declare r casino_private.rooms; s casino_private.seats; next_player uuid; pocket text; d int; p int; gross bigint; stake bigint; h jsonb; totalbet bigint; net bigint; is_natural boolean; cap_enabled boolean;
 fee bigint; fee_due bigint; fee_stake bigint; balance bigint;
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
 fee_stake:=totalbet;
 if s.insurance>0 then totalbet:=totalbet+s.insurance;
 if cardinality(r.dealer)=2 and casino_private.score(r.dealer)=21 then gross:=gross+3*s.insurance;end if;end if;
 fee:=0;
 if r.game='blackjack' and r.blackjack_fee_enabled then
  if s.tournament_units is null then
   select balance_half_chips,blackjack_fee_remainder into strict balance,fee_due
   from casino_private.players where id=s.player_id for update;
  else
   balance:=s.tournament_units;
   fee_due:=s.blackjack_fee_remainder;
  end if;
  -- Amounts are stored in half chips. Keep the remainder in hundredths of a half chip.
  fee_due:=fee_due+fee_stake*3;
  fee:=least((fee_due/200)*2,((balance+gross)/2)*2);
  fee_due:=fee_due-fee*100;
  if s.tournament_units is null then
   update casino_private.players set blackjack_fee_remainder=fee_due where id=s.player_id;
  else
   update casino_private.seats set blackjack_fee_remainder=fee_due where room_id=rid and player_id=s.player_id;
  end if;
 end if;
 net:=gross-totalbet-fee;
 if cap_enabled and net>0 then
  net:=least(net,greatest(0,6000-s.session_net_units));
 end if;
 perform casino_private.credit(rid,s.player_id,totalbet+net);
 insert into casino_private.results(room_id,round_no,player_id,net_units,detail,ended,wager_units,payout_units,fee_units)
 values(rid,r.round_no,s.player_id,net,coalesce(pocket,'Dealer '||d),now(),totalbet,totalbet+net+fee,fee);
 update casino_private.seats set session_net_units=session_net_units+net,
 action=case when net>0 then 'won' when net=0 and gross>totalbet+fee then 'win capped' when net=0 then 'push' else 'lost' end where room_id=rid and player_id=s.player_id;
 end loop;
 update casino_private.rooms set phase='settled',round_no=r.round_no,dealer=r.dealer,result=coalesce(pocket,'Dealer '||d),turn_id=null,deadline=null where id=rid;
 if (r.config->>'rounds')::int>0 and r.round_no>=(r.config->>'rounds')::int then
 insert into casino_private.rankings select rid,player_id,tournament_units,dense_rank() over(order by tournament_units desc) from casino_private.seats where room_id=rid;
 update casino_private.rooms set status='finished' where id=rid;end if;
end $$;



create or replace function public.fc_act(rid uuid, command text, payload jsonb, request_id uuid, expected_round int)
returns void language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.member();r casino_private.rooms;s casino_private.seats;qty int; entry record;admin_ok boolean;
begin
 select * into strict r from casino_private.rooms where id=rid for update;
 select (admin or host_games) into admin_ok from casino_private.players where id=uid;
 if exists(select from casino_private.actions a where a.id=request_id and a.player_id=uid and a.room_id=rid) then return;end if;
 insert into casino_private.actions values(request_id,rid,uid,now());
 select * into s from casino_private.seats where room_id=rid and player_id=uid;
 if command='join' then
 if s.player_id is not null then return;end if;
 if r.status<>'open' or ((r.config->>'rounds')::int>0 and r.round_no>0) or (select count(*) from casino_private.seats where room_id=rid)>=(r.config->>'capacity')::int then raise exception 'Table unavailable';end if;
 if payload ? 'seat' then
  qty:=(payload->>'seat')::int;
  if qty is null or qty not between 1 and (r.config->>'capacity')::int then raise exception 'Choose a valid seat';end if;
  if exists(select from casino_private.seats where room_id=rid and seat_no=qty) then raise exception 'That seat was just taken. Choose another seat.';end if;
 else
  select n into qty from generate_series(1,(r.config->>'capacity')::int) n
  where not exists(select from casino_private.seats where room_id=rid and seat_no=n) order by n limit 1;
 end if;
 insert into casino_private.seats(room_id,player_id,tournament_units,seat_no)
 values(rid,uid,case when (r.config->>'rounds')::int>0 then (r.config->>'start')::bigint*200 end,qty);return;
 end if;
 if s.player_id is null and not admin_ok then raise exception 'Join the table first';end if;
 if command='leave' then
 if r.phase in ('playing','betting') and s.wager>0 or (r.config->>'rounds')::int>0 and r.round_no>0 and r.status<>'finished' then raise exception 'Finish the game first';end if;
 delete from casino_private.seats where room_id=rid and player_id=uid;return;end if;
 if command='chat' then
 if s.player_id is null or coalesce(length(trim(payload->>'body')),0) not between 1 and 500 then raise exception 'Invalid message';end if;
 insert into casino_private.messages(room_id,player_id,body) values(rid,uid,trim(payload->>'body'));return;end if;
 if r.status<>'open' or expected_round is distinct from r.round_no then raise exception 'Refresh table';end if;
 if command='tick' then perform casino_private.advance(rid);return;end if;
 if command='start' then
 if r.phase not in ('settled','waiting') then raise exception 'Round already active';end if;
 if (r.config->>'rounds')::int>0 and not admin_ok then raise exception 'Host starts tournament rounds';end if;
 update casino_private.seats set cards='{}',bets='{}',wager=0,insurance=0,action='waiting',hands='[]' where room_id=rid;
 update casino_private.rooms set phase='betting',round_no=round_no+1,dealer='{}',result=null,deadline=clock_timestamp()+make_interval(secs=>(r.config->>'seconds')::int) where id=rid;return;end if;
 if s.player_id is null or clock_timestamp()>=r.deadline then raise exception 'Action window closed';end if;
 if command='bet' and r.phase='betting' then
 if s.wager>0 then raise exception 'Wager already locked';end if;
 if r.game='roulette' then
 qty:=0;
 for entry in select * from jsonb_each_text(payload->'bets') loop
 if casino_private.wager_cents(entry.value)<=0 or not exists(select from casino_private.roulette_bets where label=entry.key and american=(r.config->>'american')::bool) then raise exception 'Invalid roulette bet';end if;
 qty:=qty+casino_private.wager_cents(entry.value);end loop;
 else qty:=casino_private.wager_cents(payload->>'amount');end if;
 if qty is null or qty not between casino_private.wager_cents(r.config->>'min') and casino_private.wager_cents(r.config->>'max') then raise exception 'Wager outside table limits';end if;
 if r.game='blackjack' and coalesce((r.config->>'insurance')::bool,false) and coalesce((payload->>'insurance')::bool,false) then
 perform casino_private.credit(rid,uid,-qty);update casino_private.seats set insurance=qty where room_id=rid and player_id=uid;end if;
 perform casino_private.credit(rid,uid,-2*qty);
 update casino_private.seats set wager=qty,bets=case when r.game='roulette' then (select jsonb_object_agg(b.key,casino_private.wager_cents(b.value)) from jsonb_each_text(payload->'bets') b) else '{}'::jsonb end,action='ready' where room_id=rid and player_id=uid;return;end if;
 if r.phase<>'playing' or r.turn_id is distinct from uid or s.action<>'playing' or r.game<>'blackjack' then raise exception 'Wait for your turn';end if;
 case command
 when 'stand' then update casino_private.seats set action='stand' where room_id=rid and player_id=uid;
 when 'hit','double' then
 if command='double' then if not coalesce((r.config->>'doubling')::bool,true) or cardinality(s.cards)<>2 then raise exception 'Double on first two cards';end if;perform casino_private.credit(rid,uid,-2*s.wager);s.wager:=s.wager*2;end if;
 s.cards:=array_append(s.cards,casino_private.draw(rid));
 update casino_private.seats set cards=s.cards,wager=s.wager,action=case when command='double' or casino_private.score(s.cards)>=21 then 'stand' else 'playing' end where room_id=rid and player_id=uid;
 when 'split' then
 if not coalesce((r.config->>'splitting')::bool,true) or cardinality(s.cards)<>2 or s.hands<>'[]' or s.cards[1]%13<>s.cards[2]%13 then raise exception 'Split requires a matching pair';end if;
 perform casino_private.credit(rid,uid,-2*s.wager);
 update casino_private.seats set hands=jsonb_build_array(jsonb_build_object('pending',s.cards[2],'stake',s.wager)),cards=array[s.cards[1],casino_private.draw(rid)],action=case when s.cards[1]%13=0 then 'stand' else 'playing' end where room_id=rid and player_id=uid;
 when 'surrender' then
 if not coalesce((r.config->>'surrender')::bool,false) or cardinality(s.cards)<>2 or s.hands<>'[]' then raise exception 'Surrender unavailable';end if;
 update casino_private.seats set action='surrender' where room_id=rid and player_id=uid;
 else raise exception 'Unknown action';end case;
 update casino_private.rooms set deadline=clock_timestamp()+make_interval(secs=>(r.config->>'seconds')::int) where id=rid;
 perform casino_private.advance(rid);
end $$;


create or replace function public.fc_room_create(title text, game text, options jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare uid uuid:=casino_private.member(); rid uuid; cfg jsonb;
begin
 if not exists(select from casino_private.players where id=uid and (admin or host_games)) then raise exception 'Host permission required';end if;
 cfg:='{"min":0.10,"max":100,"capacity":15,"seconds":30,"rounds":0,"start":1000,"decks":6,"american":false,"soft17":false,"visible":true}'::jsonb||options;
 if length(trim(title)) not between 1 and 60 or casino_private.wager_cents(cfg->>'min') not between 10 and 10000000 or casino_private.wager_cents(cfg->>'max') not between casino_private.wager_cents(cfg->>'min') and 10000000 or (cfg->>'capacity')::int not between 1 and 15 or (cfg->>'seconds')::int not between 10 and 180 or (cfg->>'decks')::int not between 1 and 8 or (cfg->>'start')::int not between 1 and 1000000 or (cfg->>'rounds')::int not between 0 and 200 then raise exception 'Invalid settings';end if;
 if game='blackjack' and (cfg->>'decks')::int*52<((cfg->>'capacity')::int+1)*10 then raise exception 'Increase decks or reduce seats';end if;
 insert into casino_private.rooms(name,game,config) values(trim(title),game,cfg) returning id into rid;return rid;end $$;

create or replace function public.fc_view(rid uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=auth.uid();me casino_private.players;r casino_private.rooms;output jsonb;
begin
 select * into me from casino_private.players where id=uid and active;
 if not found then return jsonb_build_object('member',false);end if;
 select jsonb_build_object('member',true,'id',uid,'name',me.display_name,'chips',me.balance_half_chips/200.0,'admin',me.admin,
 'seat',(select room_id from casino_private.seats where player_id=uid),
 'tables',(select coalesce(jsonb_agg(to_jsonb(t) order by name),'[]') from (select g.id,g.name,g.game,g.status,g.phase,g.round_no,g.config,count(s.player_id) as seated from casino_private.rooms g left join casino_private.seats s on s.room_id=g.id group by g.id)t),
 'history',(select coalesce(jsonb_agg(to_jsonb(h)),'[]') from (select g.name,x.round_no,x.net_units/200.0 as net,x.detail,x.ended from casino_private.results x join casino_private.rooms g on g.id=x.room_id where x.player_id=uid order by ended desc limit 30)h),
 'leaders',(select coalesce(jsonb_agg(to_jsonb(l)),'[]') from (select p.display_name,count(*) wins from casino_private.rankings k join casino_private.players p on p.id=k.player_id where k.place=1 group by p.id order by wins desc limit 20)l)) into output;
 if rid is null then return output;end if;
 if not me.admin and not exists(select from casino_private.seats where room_id=rid and player_id=uid) then raise exception 'Join table first';end if;
 select * into strict r from casino_private.rooms where id=rid;
 return output||jsonb_build_object('room',jsonb_build_object('id',rid,'name',r.name,'game',r.game,'phase',r.phase,'status',r.status,'round',r.round_no,'config',r.config,'turn',r.turn_id,'deadline',r.deadline,'result',r.result,'spin_started_at',r.spin_started_at,'server_time',clock_timestamp(),
 'blackjack_fee_enabled',r.blackjack_fee_enabled,
 'my_blackjack_fee',case when r.game='blackjack' and r.phase='settled' then
   (select x.fee_units/200.0 from casino_private.results x where x.room_id=r.id and x.round_no=r.round_no and x.player_id=uid) end,
 'session_win_cap',(select c.session_win_cap from casino_private.club c where c.singleton),
 'my_session_net',(select s.session_net_units/200.0 from casino_private.seats s where s.room_id=r.id and s.player_id=uid),
 'my_roulette_bets',case when r.game='roulette' then
   (select jsonb_object_agg(b.key,b.value::numeric/100) from casino_private.seats s cross join lateral jsonb_each_text(s.bets) b where s.room_id=r.id and s.player_id=uid) end,
 'my_roulette_net',case when r.game='roulette' and r.phase='settled' then
   (select x.net_units/200.0 from casino_private.results x where x.room_id=r.id and x.round_no=r.round_no and x.player_id=uid) end,
 'dealer',case when r.phase='playing' then r.dealer[1:1] else r.dealer end,
 'seats',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'seat_no',s.seat_no,'name',p.display_name,'chips',coalesce(s.tournament_units,p.balance_half_chips)/200.0,'wager',s.wager/100.0,'action',s.action,'cards',case when p.id=uid or (r.config->>'visible')::bool or r.phase='settled' then s.cards else '{}'::int[] end) order by s.joined),'[]') from casino_private.seats s join casino_private.players p on p.id=s.player_id where s.room_id=rid),
 'chat',(select coalesce(jsonb_agg(to_jsonb(m) order by m.sent),'[]') from (select m.id,p.display_name,m.body,m.sent from casino_private.messages m join casino_private.players p on p.id=m.player_id where m.room_id=rid and m.sent>clock_timestamp()-interval '1 hour' order by m.sent desc limit 50)m)));
end $$;



create or replace function public.fc_chip_activity(page_no integer default 0) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from casino_private.players where id=auth.uid() and active and admin) then raise exception 'Administrator access required';end if;
 if page_no is null or page_no<0 or page_no>10000 then raise exception 'Invalid history page';end if;
 return (
  select coalesce(jsonb_agg(to_jsonb(activity) order by at desc,event_id desc),'[]'::jsonb) from (
   select * from (
    select c.created_at as at,c.request_id::text as event_id,p.display_name as player,'cash_out' as kind,
           null::text as game,null::text as table_name,c.units/200.0 as chips,null::numeric as wager,null::numeric as net,null::numeric as fee
    from casino_private.play_chip_cashouts c join casino_private.players p on p.id=c.player_id
    where c.created_at>=now()-interval '7 days'
    union all
    select x.ended,x.room_id::text||':'||x.round_no||':'||x.player_id,p.display_name,'round',
           r.game,r.name,x.payout_units/200.0,x.wager_units/200.0,x.net_units/200.0,x.fee_units/200.0
    from casino_private.results x join casino_private.players p on p.id=x.player_id
    join casino_private.rooms r on r.id=x.room_id
    where x.ended>=now()-interval '7 days'
   ) events order by at desc,event_id desc limit 51 offset page_no*50
  ) activity
 );
end $$;

create or replace function public.fc_member_profit_loss() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from casino_private.players where id=auth.uid() and active and admin) then
  raise exception 'Administrator access required';
 end if;

 return (
  with totals as (
   select x.player_id, count(*) as rounds,
    sum(x.net_units) filter (where r.game='blackjack') as blackjack_units,
    sum(x.net_units) filter (where r.game='roulette') as roulette_units,
    sum(x.net_units) as total_units
   from casino_private.results x
   join casino_private.rooms r on r.id=x.room_id
   where x.ended>=now()-interval '7 days'
   group by x.player_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
   'name',p.display_name,'active',p.active,'rounds',coalesce(t.rounds,0),
   'blackjack',coalesce(t.blackjack_units,0)/200.0,'roulette',coalesce(t.roulette_units,0)/200.0,
   'total',coalesce(t.total_units,0)/200.0
  ) order by lower(p.display_name),p.id),'[]'::jsonb)
  from casino_private.players p left join totals t on t.player_id=p.id
 );
end $$;

create or replace function public.fc_admin_players() returns jsonb language plpgsql security definer set search_path='' as $$
begin perform casino_private.require_admin();return (select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',display_name,'chips',balance_half_chips/200.0) order by display_name),'[]') from casino_private.players);end $$;

create or replace function public.fc_cash_out_chips(request_id uuid) returns numeric
language plpgsql security definer set search_path='' as $$
declare
 uid uuid:=casino_private.member();
 balance bigint;
begin
 if request_id is null then raise exception 'Request ID required';end if;
 select balance_half_chips into strict balance from casino_private.players where id=uid for update;
 select units into balance from casino_private.play_chip_cashouts c where c.request_id=$1 and c.player_id=uid;
 if found then return balance/200.0;end if;
 if exists(select 1 from casino_private.seats where player_id=uid) then raise exception 'Leave your table before clearing your chips';end if;
 select balance_half_chips into strict balance from casino_private.players where id=uid;
 if balance=0 then return 0;end if;
 update casino_private.players set balance_half_chips=0 where id=uid;
 insert into casino_private.play_chip_cashouts(request_id,player_id,units) values($1,uid,balance);
 return balance/200.0;
end $$;

create or replace function public.fc_redeem(token text, player_name text, accepted boolean, agreement_version text)
returns void language plpgsql security definer set search_path='' as $$
declare invitation casino_private.invitations;
begin
  if auth.uid() is null or accepted is distinct from true or agreement_version is distinct from '1'
    or length(token) is distinct from 64 then raise exception 'Invitation or agreement invalid'; end if;
  select * into invitation from casino_private.invitations where digest=pg_catalog.sha256(convert_to(token,'UTF8'))
    and not revoked and redeemed_by is null and expires_at>clock_timestamp() for update;
  if not found then raise exception 'Invitation unavailable'; end if;
  insert into casino_private.players(id,display_name,balance_half_chips)
    values(auth.uid(),trim(player_name),200*invitation.starting_chips);
  insert into casino_private.agreements(player_id,version) values(auth.uid(),'1');
  update casino_private.invitations set redeemed_by=auth.uid() where digest=invitation.digest;
end $$;

create or replace function public.fc_chip_adjust(request_id uuid, player_id uuid, mode text, amount integer, reason text)
returns bigint language plpgsql security definer set search_path='' as $$
declare
  actor_id uuid := casino_private.require_admin();
  prior bigint;
  result bigint;
  receipt casino_private.chip_adjustments;
begin
  if request_id is null or amount is null or mode is null or mode not in ('add','remove','reset')
    or amount not between 0 and 1000000 or coalesce(length(trim(reason)),0) not between 1 and 240
    then raise exception 'Invalid adjustment'; end if;
  perform pg_advisory_xact_lock(hashtextextended(request_id::text,0));
  select a.* into receipt from casino_private.chip_adjustments a where a.request_id=$1;
  if found then
    if (receipt.actor,receipt.player_id,receipt.mode,receipt.amount,receipt.reason)
      is distinct from (actor_id,$2,$3,$4,trim($5)) then raise exception 'Request already used'; end if;
    return receipt.after_units;
  end if;
  select p.balance_half_chips into strict prior from casino_private.players p where p.id=$2 for update;
  result := case mode when 'reset' then amount::bigint*200 when 'add' then prior+amount::bigint*200 else prior-amount::bigint*200 end;
  if result < 0 then raise exception 'Insufficient chips'; end if;
  update casino_private.players p set balance_half_chips=result where p.id=$2;
  insert into casino_private.chip_adjustments values($1,actor_id,$2,prior,result,$3,$4,trim($5),now());
  return result;
end $$;

create or replace function public.fc_extras(rid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=casino_private.member();begin if not casino_private.can_watch(rid) then raise exception 'Join first';end if;
 return jsonb_build_object('reactions',(select coalesce(jsonb_object_agg(mid,emojis),'{}') from (select m.id as mid,string_agg(x.emoji,'') as emojis from casino_private.messages m join casino_private.reactions x on x.message_id=m.id where m.room_id=rid and m.sent>now()-interval '1 hour' group by m.id)z),
 'recent',(select coalesce(jsonb_agg(detail order by round_no desc),'[]') from (select distinct round_no,detail from casino_private.results where room_id=rid order by round_no desc limit 12)z),
 'ranks',(select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'units',k.units/100.0,'place',k.place) order by k.place),'[]') from casino_private.rankings k join casino_private.players p on p.id=k.player_id where room_id=rid));end $$;

commit;
