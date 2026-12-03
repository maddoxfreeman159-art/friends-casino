begin;

alter table casino_private.club add column roulette_fee boolean not null default false;
alter table casino_private.rooms add column roulette_fee_enabled boolean not null default false;
alter table casino_private.players add column roulette_fee_remainder bigint not null default 0 check (roulette_fee_remainder between 0 and 199);
alter table casino_private.seats add column roulette_fee_remainder bigint not null default 0 check (roulette_fee_remainder between 0 and 199);
alter table casino_private.results add column roulette_fee_units bigint check (roulette_fee_units>=0);

create or replace function casino_private.set_betting_deadline() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.game='roulette' then
  if old.phase='settled' and old.spin_started_at + interval '10 seconds' > clock_timestamp() then
   raise exception 'Wait for the ball to settle before opening betting';
  end if;
  new.deadline := clock_timestamp() + interval '25 seconds';
  new.spin_started_at := null;
  if old.phase is distinct from new.phase then
   select c.roulette_fee into strict new.roulette_fee_enabled from casino_private.club c where c.singleton;
  end if;
 else
  if old.phase is distinct from new.phase then
   new.deadline := null;
   select c.blackjack_fee into strict new.blackjack_fee_enabled from casino_private.club c where c.singleton;
  elsif new.deadline is not null then
   new.deadline := clock_timestamp() + interval '15 seconds';
  end if;
 end if;
 return new;
end $$;

create or replace function public.fc_manage(cmd text,target uuid default null,args jsonb default '{}') returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=casino_private.member(); a boolean; h boolean; r casino_private.rooms;p record; rid uuid; t text; 
begin select admin,host_games into a,h from casino_private.players where id=u;
 if not a and not(h and cmd in ('pause','resume','close','announce')) then raise exception 'Permission required';end if;
 if cmd='inspect' then return jsonb_build_object('size',pg_database_size(current_database()),'invites',(select coalesce(jsonb_agg(jsonb_build_object('id',encode(digest,'hex'),'expires',expires_at,'chips',starting_chips)),'[]') from casino_private.invitations where not revoked and redeemed_by is null and expires_at>now()),'audit',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select p.display_name,a.mode,a.amount,a.reason,a.created_at from casino_private.chip_adjustments a join casino_private.players p on p.id=a.player_id order by created_at desc limit 20)x));
 elsif cmd='revoke' then update casino_private.invitations set revoked=true where digest=decode(args->>'id','hex') and redeemed_by is null;
 elsif cmd in ('mute','unmute','host','unhost','suspend','approve') then
 if target=u or exists(select from casino_private.players where id=target and admin) then raise exception 'Owner protected';end if;
 update casino_private.players set active=case when cmd='suspend' then false when cmd='approve' then true else active end,muted=case when cmd='mute' then true when cmd='unmute' then false else muted end,host_games=case when cmd='host' then true when cmd='unhost' then false else host_games end where id=target;
 elsif cmd='reset_all' then for p in select id from casino_private.players order by id loop perform public.fc_chip_adjust(gen_random_uuid(),p.id,'reset',(args->>'amount')::int,args->>'reason');end loop;
 elsif cmd='settings' then
 if coalesce(length(trim(args->>'name')),0) not between 1 and 50 or coalesce(length(args->>'logo'),0)>400 or (coalesce(args->>'logo','')<>'' and args->>'logo' !~ '^https://') then raise exception 'Invalid branding';end if;
 update casino_private.club set name=trim(args->>'name'),logo=coalesce(args->>'logo',''),blackjack=(args->>'blackjack')::bool,roulette=(args->>'roulette')::bool,
 session_win_cap=coalesce((args->>'session_win_cap')::bool,session_win_cap),
 blackjack_fee=coalesce((args->>'blackjack_fee')::bool,blackjack_fee),
 roulette_fee=coalesce((args->>'roulette_fee')::bool,roulette_fee)
 where singleton=true;
 elsif cmd in ('pause','resume','close','announce') then
 select * into strict r from casino_private.rooms where id=target for update;
 if cmd='announce' then if coalesce(length(trim(args->>'body')),0) not between 1 and 500 then raise exception 'Invalid announcement';end if;
 insert into casino_private.messages(room_id,player_id,body,kind) values(target,u,args->>'body','host');
 elsif cmd='pause' and r.status='open' then update casino_private.rooms set status='paused' where id=target;
 elsif cmd='resume' and r.status='paused' then update casino_private.rooms set status='open',deadline=case when deadline is not null then clock_timestamp()+make_interval(secs=>(r.config->>'seconds')::int) end where id=target;
 elsif cmd='close' and r.phase in ('waiting','settled') then update casino_private.rooms set status='finished' where id=target;
 else raise exception 'Finish the active round before closing';end if;
 insert into public.fc_updates(room_id) values(target) on conflict(room_id) do update set changed_at=clock_timestamp();
 else raise exception 'Unknown operation';end if;return '{}'::jsonb;end $$;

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
 elsif r.game='roulette' and r.roulette_fee_enabled then
  if s.tournament_units is null then
   select balance_half_chips,roulette_fee_remainder into strict balance,fee_due
   from casino_private.players where id=s.player_id for update;
  else
   balance:=s.tournament_units;
   fee_due:=s.roulette_fee_remainder;
  end if;
  -- Carry fractions of a cent forward. Waive any whole cents the player cannot cover.
  fee_due:=fee_due+totalbet*5;
  fee:=least(fee_due/200,(balance+gross)/2)*2;
  if s.tournament_units is null then
   update casino_private.players set roulette_fee_remainder=fee_due%200 where id=s.player_id;
  else
   update casino_private.seats set roulette_fee_remainder=fee_due%200 where room_id=rid and player_id=s.player_id;
  end if;
 end if;
 net:=gross-totalbet-fee;
 if cap_enabled and net>0 then
  net:=least(net,greatest(0,6000-s.session_net_units));
 end if;
 perform casino_private.credit(rid,s.player_id,totalbet+net);
 insert into casino_private.results(room_id,round_no,player_id,net_units,detail,ended,wager_units,payout_units,fee_units,roulette_fee_units)
 values(rid,r.round_no,s.player_id,net,coalesce(pocket,'Dealer '||d),now(),totalbet,totalbet+net+fee,
  case when r.game='blackjack' then fee else 0 end,case when r.game='roulette' then fee end);
 update casino_private.seats set session_net_units=session_net_units+net,
 action=case when net>0 then 'won' when net=0 and gross>totalbet+fee then 'win capped' when net=0 then 'push' else 'lost' end where room_id=rid and player_id=s.player_id;
 end loop;
 update casino_private.rooms set phase='settled',round_no=r.round_no,dealer=r.dealer,result=coalesce(pocket,'Dealer '||d),turn_id=null,deadline=null where id=rid;
 if (r.config->>'rounds')::int>0 and r.round_no>=(r.config->>'rounds')::int then
 insert into casino_private.rankings select rid,player_id,tournament_units,dense_rank() over(order by tournament_units desc) from casino_private.seats where room_id=rid;
 update casino_private.rooms set status='finished' where id=rid;end if;
end $$;

create or replace function public.fc_view(rid uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=auth.uid();me casino_private.players;r casino_private.rooms;output jsonb;
begin
 select * into me from casino_private.players where id=uid and active;
 if not found then return jsonb_build_object('member',false,'inactive',exists(select 1 from casino_private.players p where p.id=uid));end if;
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
 'blackjack_motion',r.blackjack_motion,
 'my_seat_expires_at',(select s.last_active_at+interval '5 minutes' from casino_private.seats s where s.room_id=r.id and s.player_id=uid),
 'my_roulette_bets',case when r.game='roulette' then
   (select jsonb_object_agg(b.key,b.value::numeric/100) from casino_private.seats s cross join lateral jsonb_each_text(s.bets) b where s.room_id=r.id and s.player_id=uid) end,
 'roulette_fee_enabled',r.roulette_fee_enabled,
 'my_roulette_fee',case when r.game='roulette' and r.phase='settled' then
   (select x.roulette_fee_units/200.0 from casino_private.results x where x.room_id=r.id and x.round_no=r.round_no and x.player_id=uid) end,
 'my_roulette_net',case when r.game='roulette' and r.phase='settled' then
   (select x.net_units/200.0 from casino_private.results x where x.room_id=r.id and x.round_no=r.round_no and x.player_id=uid) end,
 'dealer',case when r.phase='playing' then r.dealer[1:1] else r.dealer end,
 'seats',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'seat_no',s.seat_no,'name',p.display_name,'chips',coalesce(s.tournament_units,p.balance_half_chips)/200.0,'wager',s.wager/100.0,'action',s.action,'cards',s.cards,'split_cards',coalesce(s.hands->0->'cards','[]'::jsonb)) order by s.joined),'[]') from casino_private.seats s join casino_private.players p on p.id=s.player_id where s.room_id=rid),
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
           null::text as game,null::text as table_name,c.units/200.0 as chips,null::numeric as wager,null::numeric as net,null::numeric as fee, null::text as actor, null::text as mode,
           null::numeric as before_balance,null::numeric as after_balance,null::text as reason
    from casino_private.play_chip_cashouts c join casino_private.players p on p.id=c.player_id
    where c.created_at>=now()-interval '7 days'
    union all
    select x.ended,x.room_id::text||':'||x.round_no||':'||x.player_id,p.display_name,'round',
           r.game,r.name,x.payout_units/200.0,x.wager_units/200.0,x.net_units/200.0,coalesce(x.roulette_fee_units,x.fee_units)/200.0,null,null,null,null,null
    from casino_private.results x join casino_private.players p on p.id=x.player_id
    join casino_private.rooms r on r.id=x.room_id
    where x.ended>=now()-interval '7 days'
    union all
    select a.created_at,'adjust:'||a.request_id,p.display_name,'adjustment',
           null,null,abs(a.after_units-a.before_units)/200.0,null,null,null,
           admin.display_name,a.mode,a.before_units/200.0,a.after_units/200.0,nullif(a.reason,'')
    from casino_private.chip_adjustments a
    join casino_private.players p on p.id=a.player_id
    join casino_private.players admin on admin.id=a.actor
    where a.created_at>=now()-interval '7 days'
   ) events order by at desc,event_id desc limit 51 offset page_no*50
  ) activity
 );
end $$;

commit;
