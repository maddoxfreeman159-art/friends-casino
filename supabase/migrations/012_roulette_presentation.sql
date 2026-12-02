alter table casino_private.rooms add column spin_started_at timestamptz;

create or replace function casino_private.set_betting_deadline() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.game='roulette' then
  if old.phase='settled' and old.spin_started_at + interval '10 seconds' > clock_timestamp() then
   raise exception 'Wait for the ball to settle before opening betting';
  end if;
  new.deadline := clock_timestamp() + interval '25 seconds';
  new.spin_started_at := null;
 else
  new.deadline := clock_timestamp() + interval '10 seconds';
 end if;
 return new;
end $$;

create function casino_private.mark_roulette_spin() returns trigger
language plpgsql set search_path='' as $$
begin
 new.spin_started_at := clock_timestamp();
 return new;
end $$;
revoke all on function casino_private.mark_roulette_spin() from public,anon,authenticated;
create trigger fc_roulette_spin before update of phase on casino_private.rooms
for each row when (new.game='roulette' and new.phase='settled' and old.phase is distinct from new.phase)
execute function casino_private.mark_roulette_spin();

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
 return output||jsonb_build_object('room',jsonb_build_object('id',rid,'name',r.name,'game',r.game,'phase',r.phase,'status',r.status,'round',r.round_no,'config',r.config,'turn',r.turn_id,'deadline',r.deadline,'result',r.result,'spin_started_at',r.spin_started_at,'server_time',clock_timestamp(),
 'dealer',case when r.phase='playing' then r.dealer[1:1] else r.dealer end,
 'seats',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'seat_no',s.seat_no,'name',p.display_name,'chips',coalesce(s.tournament_units,p.balance_half_chips)/2.0,'wager',s.wager,'action',s.action,'cards',case when p.id=uid or (r.config->>'visible')::bool or r.phase='settled' then s.cards else '{}'::int[] end) order by s.joined),'[]') from casino_private.seats s join casino_private.players p on p.id=s.player_id where s.room_id=rid),
 'chat',(select coalesce(jsonb_agg(to_jsonb(m) order by m.sent),'[]') from (select m.id,p.display_name,m.body,m.sent from casino_private.messages m join casino_private.players p on p.id=m.player_id where m.room_id=rid and m.sent>clock_timestamp()-interval '1 hour' order by m.sent desc limit 50)m)));
end $$;

create or replace function public.fc_seating(rid uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare viewer uuid:=casino_private.member(); info jsonb;
begin
 select jsonb_build_object(
   'id',r.id,'name',r.name,'game',r.game,'config',r.config,'round',r.round_no,
   'available',r.status='open' and ((r.config->>'rounds')::int=0 or r.round_no=0),
   'seats',(select coalesce(jsonb_agg(jsonb_build_object('seat_no',s.seat_no,'name',p.display_name) order by s.seat_no),'[]')
      from casino_private.seats s join casino_private.players p on p.id=s.player_id where s.room_id=r.id)
 ) into info from casino_private.rooms r where r.id=rid;
 if info is null then raise exception 'Table unavailable';end if;
 return info;
end $$;
revoke all on function public.fc_seating(uuid) from public,anon;
grant execute on function public.fc_seating(uuid) to authenticated;
