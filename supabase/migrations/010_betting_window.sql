create function casino_private.set_betting_deadline() returns trigger
language plpgsql set search_path='' as $$
begin
 new.deadline := clock_timestamp() + interval '10 seconds';
 return new;
end $$;
revoke all on function casino_private.set_betting_deadline() from public, anon, authenticated;
create trigger fc_betting_window before update of phase,status on casino_private.rooms
for each row when (new.phase='betting' and new.status='open'
 and (old.phase is distinct from new.phase or old.status is distinct from new.status))
execute function casino_private.set_betting_deadline();
