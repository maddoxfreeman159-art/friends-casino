create table casino_private.name_signin_attempts (
 player_id uuid primary key references casino_private.players(id) on delete cascade,
 window_started timestamptz not null,
 attempts integer not null check (attempts>0)
);
alter table casino_private.name_signin_attempts enable row level security;

create function public.fc_lookup_guest_login(player_name text) returns text
language plpgsql security definer set search_path='' as $$
declare
 normalized text:=lower(regexp_replace(trim(player_name),'[[:space:]]+',' ','g'));
 matches uuid[];
 candidate text;
 tries integer;
 current_time_at timestamptz:=clock_timestamp();
begin
 if coalesce(length(normalized),0) not between 1 and 40 then return null;end if;
 select array_agg(q.id) into matches from (
  select p.id
  from casino_private.players p
  join auth.users u on u.id=p.id
  where p.active and not p.admin and u.email like '%@friends-casino.invalid'
    and lower(regexp_replace(trim(p.display_name),'[[:space:]]+',' ','g'))=normalized
  limit 2
 ) q;
 if coalesce(cardinality(matches),0)<>1 then return null;end if;
 insert into casino_private.name_signin_attempts as a(player_id,window_started,attempts)
 values(matches[1],current_time_at,1)
 on conflict (player_id) do update set
  window_started=case when a.window_started<=current_time_at-interval '15 minutes' then current_time_at else a.window_started end,
  attempts=case when a.window_started<=current_time_at-interval '15 minutes' then 1 else least(a.attempts+1,11) end
 returning attempts into tries;
 if tries>10 then return null;end if;
 select lower(u.email) into candidate from auth.users u where u.id=matches[1];
 return candidate;
end $$;
revoke all on function public.fc_lookup_guest_login(text) from public,anon,authenticated;
grant execute on function public.fc_lookup_guest_login(text) to service_role;
