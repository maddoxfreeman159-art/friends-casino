create table casino_private.owner_invitation (
 singleton boolean primary key default true check(singleton),
 email text not null,
 claimed_at timestamptz
);
alter table casino_private.owner_invitation enable row level security;
create function public.fc_accept_owner(display_name text, accepted boolean, agreement_version text)
returns void language plpgsql security definer set search_path='' as $$
declare owner_email text;
begin
 if auth.uid() is null or accepted is distinct from true or agreement_version is distinct from '1' or coalesce(length(trim(display_name)),0) not between 1 and 40 then raise exception 'Invalid acceptance'; end if;
 select email into owner_email from casino_private.owner_invitation where singleton and claimed_at is null for update;
 if not found or not exists(select 1 from auth.users u where u.id=auth.uid() and lower(u.email)=owner_email and u.email_confirmed_at is not null) then raise exception 'Owner invitation unavailable'; end if;
 insert into casino_private.players(id,display_name,balance_half_chips,admin) values(auth.uid(),trim(display_name),0,true);
 insert into casino_private.agreements(player_id,version) values(auth.uid(),'1');
 update casino_private.owner_invitation set claimed_at=clock_timestamp() where singleton;
end $$;
revoke all on function public.fc_accept_owner(text,boolean,text) from public,anon;
grant execute on function public.fc_accept_owner(text,boolean,text) to authenticated;