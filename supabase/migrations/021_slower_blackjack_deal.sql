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
 update casino_private.seats set hands=jsonb_build_array(jsonb_build_object('score',casino_private.score(s.cards),'stake',s.wager,'cards',s.cards)),cards=array[(s.hands->0->>'pending')::int,casino_private.draw(rid)],wager=(s.hands->0->>'stake')::int,action=case when (s.hands->0->>'pending')::int%13=0 then 'stand' else 'playing' end where room_id=rid and player_id=s.player_id;
 end if;end loop;
 select player_id into next_player from casino_private.seats where room_id=rid and action='playing' order by joined,player_id limit 1;
 if next_player is not null then
 if r.turn_id is distinct from next_player or r.phase='betting' then update casino_private.rooms set turn_id=next_player,deadline=clock_timestamp()+make_interval(secs=>(r.config->>'seconds')::int)+case when r.phase='betting' then
  -- Match the opening deal: two cards per player and dealer, 900 ms apart.
  interval '1.8 seconds' + interval '0.9 seconds' *
   (2 * ((select count(*) from casino_private.seats where room_id=rid and wager>0)+1)-1)
 else interval '0' end where id=rid;end if;return;end if;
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



