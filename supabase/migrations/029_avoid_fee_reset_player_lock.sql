create or replace function public.fc_reset_blackjack_fee_report() returns void
language plpgsql security definer set search_path='' as $$
begin
 -- Settlements may already hold a player lock before collecting fees.
 if not exists(select 1 from casino_private.players where id=auth.uid() and active and admin) then
  raise exception 'Administrator access required';
 end if;

 update casino_private.blackjack_fee_totals
 set reset_units=collected_units,reset_at=clock_timestamp()
 where singleton;

 update casino_private.blackjack_fees_by_player
 set reset_units=collected_units
 where reset_units<>collected_units;
end $$;
