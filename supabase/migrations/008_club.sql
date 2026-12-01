alter table casino_private.players add column host_games boolean not null default false,add column muted boolean not null default false,add column seen timestamptz;
alter table casino_private.messages add column kind text default 'chat';
create table casino_private.reactions(message_id bigint references casino_private.messages on delete cascade,player_id uuid references casino_private.players,emoji text not null,primary key(message_id,player_id));
alter table casino_private.reactions enable row level security;
create table casino_private.club(singleton boolean primary key default true check(singleton),name text not null default 'Friends Casino',logo text not null default '',blackjack boolean not null default true,roulette boolean not null default true);
insert into casino_private.club(singleton) values(true);
alter table casino_private.club enable row level security;
create function public.fc_club() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=casino_private.member();begin return (select to_jsonb(c) from casino_private.club c)||jsonb_build_object('host',(select admin or host_games from casino_private.players where id=u),'online',(select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'table',r.name) order by p.display_name),'[]') from casino_private.players p left join casino_private.seats s on s.player_id=p.id left join casino_private.rooms r on r.id=s.room_id where p.active and p.seen>now()-interval '3 minutes'));end $$;
create function public.fc_heartbeat() returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=casino_private.member();begin update casino_private.players set seen=now() where id=u and (seen is null or seen<now()-interval '45 seconds');end $$;
create function public.fc_manage(cmd text,target uuid default null,args jsonb default '{}') returns jsonb language plpgsql security definer set search_path='' as $$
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
 update casino_private.club set name=trim(args->>'name'),logo=coalesce(args->>'logo',''),blackjack=(args->>'blackjack')::bool,roulette=(args->>'roulette')::bool;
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
create function casino_private.guard_chat() returns trigger language plpgsql set search_path='' as $$
begin if new.kind='chat' and exists(select from casino_private.players where id=new.player_id and muted) then raise exception 'Chat muted';end if;return new;end $$;
create trigger fc_guard_chat before insert on casino_private.messages for each row execute function casino_private.guard_chat();
create function casino_private.guard_game() returns trigger language plpgsql set search_path='' as $$
begin if exists(select from casino_private.club c where not (case new.game when 'blackjack' then c.blackjack else c.roulette end)) then raise exception 'Game disabled';end if;return new;end $$;
create trigger fc_guard_game before insert or update of round_no on casino_private.rooms for each row when(new.phase in ('waiting','betting')) execute function casino_private.guard_game();
create function public.fc_react(rid uuid,mid bigint,emoji text) returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=casino_private.member();begin if emoji not in ('👍','♥','🎉') or not exists(select from casino_private.seats s join casino_private.messages m on m.room_id=s.room_id where s.player_id=u and s.room_id=rid and m.id=mid and m.sent>now()-interval '1 hour') or exists(select from casino_private.players where id=u and muted) then raise exception 'Reaction unavailable';end if;
 insert into casino_private.reactions values(mid,u,emoji) on conflict(message_id,player_id) do update set emoji=excluded.emoji;
 insert into public.fc_updates(room_id) values(rid) on conflict(room_id) do update set changed_at=clock_timestamp();end $$;
create function public.fc_extras(rid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=casino_private.member();begin if not casino_private.can_watch(rid) then raise exception 'Join first';end if;
 return jsonb_build_object('reactions',(select coalesce(jsonb_object_agg(mid,emojis),'{}') from (select m.id as mid,string_agg(x.emoji,'') as emojis from casino_private.messages m join casino_private.reactions x on x.message_id=m.id where m.room_id=rid and m.sent>now()-interval '1 hour' group by m.id)z),
 'recent',(select coalesce(jsonb_agg(detail order by round_no desc),'[]') from (select distinct round_no,detail from casino_private.results where room_id=rid order by round_no desc limit 12)z),
 'ranks',(select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'units',k.units,'place',k.place) order by k.place),'[]') from casino_private.rankings k join casino_private.players p on p.id=k.player_id where room_id=rid));end $$;
revoke all on function public.fc_club(),public.fc_heartbeat(),public.fc_manage(text,uuid,jsonb),public.fc_react(uuid,bigint,text),public.fc_extras(uuid) from public,anon;
grant execute on function public.fc_club(),public.fc_heartbeat(),public.fc_manage(text,uuid,jsonb),public.fc_react(uuid,bigint,text),public.fc_extras(uuid) to authenticated;
