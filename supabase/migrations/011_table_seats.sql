alter table casino_private.seats add column seat_no integer;
with numbered as (
 select room_id,player_id,row_number() over(partition by room_id order by joined,player_id) as seat_no
 from casino_private.seats
)
update casino_private.seats s set seat_no=n.seat_no from numbered n
where s.room_id=n.room_id and s.player_id=n.player_id;
alter table casino_private.seats alter column seat_no set not null,
 add constraint fc_unique_seat unique(room_id,seat_no),
 add constraint fc_seat_range check(seat_no between 1 and 15);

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
 values(rid,uid,case when (r.config->>'rounds')::int>0 then (r.config->>'start')::int*2 end,qty);return;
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
create or replace function public.fc_view(rid uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=auth.uid();me casino_private.players;r casino_private.rooms;output jsonb;
begin
 select * into me from casino_private.players where id=uid and active;
 if not found then return jsonb_build_object('member',false);end if;
 select jsonb_build_object('member',true,'id',uid,'name',me.display_name,'chips',me.balance_half_chips/2.0,'admin',me.admin,
 'seat',(select room_id from casino_private.seats where player_id=uid),
 'tables',(select coalesce(jsonb_agg(to_jsonb(t) order by name),'[]') from (select g.id,g.name,g.game,g.status,g.phase,g.round_no,g.config,count(s.player_id) as seated from casino_private.rooms g left join casino_private.seats s on s.room_id=g.id group by g.id)t),
 'history',(select coalesce(jsonb_agg(to_jsonb(h)),'[]') from (select g.name,x.round_no,x.net_units/2.0 as net,x.detail,x.ended from casino_private.results x join casino_private.rooms g on g.id=x.room_id where x.player_id=uid order by ended desc limit 30)h),
 'leaders',(select coalesce(jsonb_agg(to_jsonb(l)),'[]') from (select p.display_name,count(*) wins from casino_private.rankings k join casino_private.players p on p.id=k.player_id where k.place=1 group by p.id order by wins desc limit 20)l)) into output;
 if rid is null then return output;end if;
 if not me.admin and not exists(select from casino_private.seats where room_id=rid and player_id=uid) then raise exception 'Join table first';end if;
 select * into strict r from casino_private.rooms where id=rid;
 return output||jsonb_build_object('room',jsonb_build_object('id',rid,'name',r.name,'game',r.game,'phase',r.phase,'status',r.status,'round',r.round_no,'config',r.config,'turn',r.turn_id,'deadline',r.deadline,'result',r.result,
 'dealer',case when r.phase='playing' then r.dealer[1:1] else r.dealer end,
 'seats',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'seat_no',s.seat_no,'name',p.display_name,'chips',coalesce(s.tournament_units,p.balance_half_chips)/2.0,'wager',s.wager,'action',s.action,'cards',case when p.id=uid or (r.config->>'visible')::bool or r.phase='settled' then s.cards else '{}'::int[] end) order by s.joined),'[]') from casino_private.seats s join casino_private.players p on p.id=s.player_id where s.room_id=rid),
 'chat',(select coalesce(jsonb_agg(to_jsonb(m) order by m.sent),'[]') from (select m.id,p.display_name,m.body,m.sent from casino_private.messages m join casino_private.players p on p.id=m.player_id where m.room_id=rid and m.sent>clock_timestamp()-interval '1 hour' order by m.sent desc limit 50)m)));
end $$;

create function public.fc_seating(rid uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare viewer uuid:=casino_private.member(); info jsonb;
begin
 select jsonb_build_object(
   'id',r.id,'name',r.name,'config',r.config,'round',r.round_no,
   'available',r.status='open' and ((r.config->>'rounds')::int=0 or r.round_no=0),
   'seats',(select coalesce(jsonb_agg(jsonb_build_object('seat_no',s.seat_no,'name',p.display_name) order by s.seat_no),'[]')
      from casino_private.seats s join casino_private.players p on p.id=s.player_id where s.room_id=r.id)
 ) into info from casino_private.rooms r where r.id=rid and r.game='blackjack';
 if info is null then raise exception 'Blackjack table unavailable';end if;
 return info;
end $$;
revoke all on function public.fc_seating(uuid) from public,anon;
grant execute on function public.fc_seating(uuid) to authenticated;
