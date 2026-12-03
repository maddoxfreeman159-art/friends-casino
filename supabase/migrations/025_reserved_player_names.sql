alter table casino_private.players add column name_released_at timestamptz;
alter table casino_private.players add constraint fc_released_name_is_inactive check(name_released_at is null or not active);

create function casino_private.name_key(name text) returns text
language sql immutable strict set search_path='' as $$
 select lower(trim(regexp_replace(name,'[[:space:]]+',' ','g')))
$$;
create table casino_private.player_name_claims (name_key text primary key);
alter table casino_private.player_name_claims enable row level security;
insert into casino_private.player_name_claims select distinct casino_private.name_key(display_name) from casino_private.players;

create function casino_private.keep_name_claim() returns trigger
language plpgsql set search_path='' as $$
declare old_key text; new_key text;
begin
 if tg_op<>'INSERT' and old.name_released_at is null then old_key:=casino_private.name_key(old.display_name);end if;
 if tg_op<>'DELETE' and new.name_released_at is null then new_key:=casino_private.name_key(new.display_name);end if;
 if old_key is not distinct from new_key then
  if tg_op='DELETE' then return old;end if;
  return new;
 end if;
 if new_key is not null then
  insert into casino_private.player_name_claims values(new_key) on conflict do nothing;
  if not found then raise exception using errcode='FC001',message='That name is already taken. Choose another player name.';end if;
 end if;
 if old_key is not null then
  perform 1 from casino_private.player_name_claims where name_key=old_key for update;
  if not exists(select 1 from casino_private.players p where p.name_released_at is null
    and p.id<>old.id and casino_private.name_key(p.display_name)=old_key) then
   delete from casino_private.player_name_claims where name_key=old_key;
  end if;
 end if;
 if tg_op='DELETE' then return old;end if;
 return new;
end $$;
create trigger fc_player_name_claim before insert or update of display_name,name_released_at or delete
 on casino_private.players for each row execute function casino_private.keep_name_claim();

create function public.fc_guest_name_taken(player_name text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from casino_private.player_name_claims c where c.name_key=casino_private.name_key(player_name))
$$;
revoke all on function public.fc_guest_name_taken(text) from public,anon,authenticated;
grant execute on function public.fc_guest_name_taken(text) to service_role;

create function casino_private.seat_requires_active_membership() returns trigger
language plpgsql set search_path='' as $$
begin
 perform 1 from casino_private.players where id=new.player_id and active for key share;
 if not found then raise exception 'Your membership is inactive';end if;
 return new;
end $$;
create trigger fc_active_seat_member before insert on casino_private.seats for each row execute function casino_private.seat_requires_active_membership();

create function public.fc_release_player_name(player_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare actor uuid:=casino_private.require_admin(); member casino_private.players;
begin
 select * into strict member from casino_private.players where id=player_id for update;
 if member.id=actor or member.admin then raise exception 'Owner account is protected';end if;
 if member.name_released_at is not null then return;end if;
 if exists(select 1 from casino_private.seats where casino_private.seats.player_id=member.id) then
  raise exception 'Wait until this member leaves their table before releasing their name';
 end if;
 update casino_private.players set active=false,name_released_at=clock_timestamp() where id=member.id;
end $$;
revoke all on function public.fc_release_player_name(uuid) from public,anon;
grant execute on function public.fc_release_player_name(uuid) to authenticated;

create or replace function public.fc_admin_players() returns jsonb language plpgsql security definer set search_path='' as $$
begin perform casino_private.require_admin();return (select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',display_name,'active',active,'name_released',name_released_at is not null,'last_seen',seen,'chips',balance_half_chips/200.0) order by display_name),'[]') from casino_private.players);end $$;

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
 'my_roulette_net',case when r.game='roulette' and r.phase='settled' then
   (select x.net_units/200.0 from casino_private.results x where x.room_id=r.id and x.round_no=r.round_no and x.player_id=uid) end,
 'dealer',case when r.phase='playing' then r.dealer[1:1] else r.dealer end,
 'seats',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'seat_no',s.seat_no,'name',p.display_name,'chips',coalesce(s.tournament_units,p.balance_half_chips)/200.0,'wager',s.wager/100.0,'action',s.action,'cards',s.cards,'split_cards',coalesce(s.hands->0->'cards','[]'::jsonb)) order by s.joined),'[]') from casino_private.seats s join casino_private.players p on p.id=s.player_id where s.room_id=rid),
 'chat',(select coalesce(jsonb_agg(to_jsonb(m) order by m.sent),'[]') from (select m.id,p.display_name,m.body,m.sent from casino_private.messages m join casino_private.players p on p.id=m.player_id where m.room_id=rid and m.sent>clock_timestamp()-interval '1 hour' order by m.sent desc limit 50)m)));
end $$;




