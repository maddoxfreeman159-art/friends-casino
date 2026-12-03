create table casino_private.blackjack_fee_totals (
 singleton boolean primary key default true check (singleton),
 collected_units bigint not null check (collected_units >= 0)
);

alter table casino_private.blackjack_fee_totals enable row level security;

create function casino_private.record_blackjack_fees() returns trigger
language plpgsql set search_path='' as $$
declare collected bigint;
begin
 select coalesce(sum(fee_units),0) into collected from inserted_results where fee_units>0;
 if collected>0 then
  update casino_private.blackjack_fee_totals
  set collected_units=collected_units+collected
  where singleton;
 end if;
 return null;
end $$;

-- Seed from retained results and start tracking new settlements without a gap.
do $$
begin
 lock table casino_private.results in share row exclusive mode;

 insert into casino_private.blackjack_fee_totals (collected_units)
 select coalesce(sum(fee_units),0) from casino_private.results where fee_units>0;

 create trigger record_blackjack_fees
 after insert on casino_private.results
 referencing new table as inserted_results
 for each statement execute function casino_private.record_blackjack_fees();
end $$;

create function public.fc_blackjack_fee_totals() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from casino_private.players where id=auth.uid() and active and admin) then
  raise exception 'Administrator access required';
 end if;

 -- The wallet stores two units per play cent.
 return jsonb_build_object(
  'total', (select collected_units/200.0 from casino_private.blackjack_fee_totals where singleton),
  'last_seven_days', (
   select coalesce(sum(fee_units),0)/200.0
   from casino_private.results
   where ended>=now()-interval '7 days' and fee_units>0
  )
 );
end $$;

revoke all on function public.fc_blackjack_fee_totals() from public,anon;
grant execute on function public.fc_blackjack_fee_totals() to authenticated;
