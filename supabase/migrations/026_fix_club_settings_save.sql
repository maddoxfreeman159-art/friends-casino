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
 blackjack_fee=coalesce((args->>'blackjack_fee')::bool,blackjack_fee)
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

