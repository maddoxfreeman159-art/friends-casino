create table public.fc_updates(room_id uuid primary key references casino_private.rooms, changed_at timestamptz not null default clock_timestamp());
alter table public.fc_updates enable row level security;
create function casino_private.can_watch(rid uuid) returns boolean language sql stable security definer set search_path='' as $$
select exists(select from casino_private.players p where p.id=auth.uid() and p.active and (p.admin or exists(select from casino_private.seats s where s.room_id=rid and s.player_id=p.id))) $$;
create policy seated_read on public.fc_updates for select to authenticated using (casino_private.can_watch(room_id));
revoke all on public.fc_updates from anon,authenticated;
grant select on public.fc_updates to authenticated;
alter publication supabase_realtime add table public.fc_updates;
create function casino_private.touch() returns trigger language plpgsql security definer set search_path='' as $$
begin insert into public.fc_updates(room_id) values(new.room_id) on conflict(room_id) do update set changed_at=clock_timestamp();return new;end $$;
create trigger fc_changed after insert on casino_private.actions for each row execute function casino_private.touch();
create extension if not exists pg_cron;
select cron.schedule('fc-housekeeping','* * * * *',$job$
 delete from casino_private.messages where sent<=clock_timestamp()-interval '1 hour';
 delete from casino_private.actions a where created<now()-interval '7 days' and exists(select from casino_private.rooms r where r.id=a.room_id and r.phase in ('settled','waiting'));
 delete from casino_private.results x using casino_private.rooms r where r.id=x.room_id and x.ended<now()-interval '7 days' and (x.round_no<r.round_no or r.phase='settled');
 do $work$ declare room record; begin for room in select id from casino_private.rooms where status='open' and deadline<=clock_timestamp() loop
 perform casino_private.advance(room.id);
 insert into public.fc_updates(room_id) values(room.id) on conflict(room_id) do update set changed_at=clock_timestamp();
 end loop;end $work$;
$job$);
create function public.fc_guest_invite_valid(token text) returns boolean language sql stable security definer set search_path='' as $$
select exists(select from casino_private.invitations where digest=sha256(convert_to(token,'UTF8')) and not revoked and redeemed_by is null and expires_at>clock_timestamp()) $$;
revoke all on function public.fc_guest_invite_valid(text) from public,anon,authenticated;
grant execute on function public.fc_guest_invite_valid(text) to service_role;
