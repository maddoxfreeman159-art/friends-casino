create or replace function casino_private.advance(rid uuid) returns void language plpgsql set search_path='' as $$
declare r casino_private.rooms; s casino_private.seats; next_player uuid; pocket text; d int; p int; gross bigint; stake bigint; h jsonb; totalbet bigint; net bigint; is_natural boolean;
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
 perform casino_private.credit(rid,s.player_id,gross);net:=gross-totalbet;
 insert into casino_private.results values(rid,r.round_no,s.player_id,net,coalesce(pocket,'Dealer '||d),now());
 update casino_private.seats set action=case when net>0 then 'won' when net=0 then 'push' else 'lost' end where room_id=rid and player_id=s.player_id;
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
 insert into casino_private.seats(room_id,player_id,tournament_units) values(rid,uid,case when (r.config->>'rounds')::int>0 then (r.config->>'start')::int*2 end);return;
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
 if entry.value::int<=0 or not exists(select from casino_private.roulette_bets where label=entry.key and american=(r.config->>'american')::bool) then raise exception 'Invalid roulette bet';end if;
 qty:=qty+entry.value::int;end loop;
 else qty:=(payload->>'amount')::int;end if;
 if qty is null or qty not between (r.config->>'min')::int and (r.config->>'max')::int then raise exception 'Wager outside table limits';end if;
 if r.game='blackjack' and coalesce((r.config->>'insurance')::bool,false) and coalesce((payload->>'insurance')::bool,false) then
 perform casino_private.credit(rid,uid,-qty);update casino_private.seats set insurance=qty where room_id=rid and player_id=uid;end if;
 perform casino_private.credit(rid,uid,-2*qty);
 update casino_private.seats set wager=qty,bets=coalesce(payload->'bets','{}'),action='ready' where room_id=rid and player_id=uid;return;end if;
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
 cfg:='{"min":1,"max":100,"capacity":15,"seconds":30,"rounds":0,"start":1000,"decks":6,"american":false,"soft17":false,"visible":true}'::jsonb||options;
 if length(trim(title)) not between 1 and 60 or (cfg->>'min')::int not between 1 and 100000 or (cfg->>'max')::int not between (cfg->>'min')::int and 100000 or (cfg->>'capacity')::int not between 1 and 15 or (cfg->>'seconds')::int not between 10 and 180 or (cfg->>'decks')::int not between 1 and 8 or (cfg->>'start')::int not between 1 and 1000000 or (cfg->>'rounds')::int not between 0 and 200 then raise exception 'Invalid settings';end if;
 if game='blackjack' and (cfg->>'decks')::int*52<((cfg->>'capacity')::int+1)*10 then raise exception 'Increase decks or reduce seats';end if;
 insert into casino_private.rooms(name,game,config) values(trim(title),game,cfg) returning id into rid;return rid;end $$;
