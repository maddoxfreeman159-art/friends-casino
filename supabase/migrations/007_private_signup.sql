create function casino_private.allow_invited_signup() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select from casino_private.owner_invitation where email=lower(new.email) and claimed_at is null) then return new;end if;
 if new.email like '%@friends-casino.invalid' and exists(select from casino_private.invitations where not revoked and redeemed_by is null and expires_at>clock_timestamp() and left(encode(digest,'hex'),24)||'@friends-casino.invalid'=new.email) then return new;end if;
 raise exception 'A Friends Casino invitation is required';
end $$;
revoke all on function casino_private.allow_invited_signup() from public,anon,authenticated;
create trigger fc_invited_signup before insert on auth.users for each row execute function casino_private.allow_invited_signup();