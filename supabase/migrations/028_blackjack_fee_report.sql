begin;

-- Block new results while backfilling and switching the collection trigger.
lock table casino_private.results in share row exclusive mode;

alter table casino_private.blackjack_fee_totals
 add column reset_units bigint not null default 0 check (reset_units between 0 and collected_units),
 add column reset_at timestamptz;

create table casino_private.blackjack_fees_by_player (
 player_id uuid primary key,
 collected_units bigint not null check (collected_units >= 0),
 reset_units bigint not null default 0 check (reset_units between 0 and collected_units)
);
alter table casino_private.blackjack_fees_by_player enable row level security;

insert into casino_private.blackjack_fees_by_player (player_id,collected_units)
select player_id,sum(fee_units)
from casino_private.results
where fee_units>0 and player_id is not null
group by player_id;

create or replace function casino_private.record_blackjack_fees() returns trigger
language plpgsql set search_path='' as $$
declare collected bigint;
begin
 select coalesce(sum(fee_units),0) into collected from inserted_results where fee_units>0;
 if collected>0 then
  -- The club row serializes collection with report resets.
  update casino_private.blackjack_fee_totals
  set collected_units=collected_units+collected
  where singleton;

  insert into casino_private.blackjack_fees_by_player as fees (player_id,collected_units)
  select player_id,sum(fee_units) from inserted_results
  where fee_units>0 and player_id is not null
  group by player_id
  on conflict (player_id) do update
  set collected_units=fees.collected_units+excluded.collected_units;
 end if;
 return null;
end $$;

create or replace function public.fc_blackjack_fee_totals() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from casino_private.players where id=auth.uid() and active and admin) then
  raise exception 'Administrator access required';
 end if;

 return (
  with player_totals as (
   select coalesce(p.display_name,'Former player') as name,
    coalesce(p.active,false) as active,
    coalesce(f.collected_units,0) as total,
    coalesce(f.collected_units-f.reset_units,0) as since_reset
   from casino_private.players p
   full join casino_private.blackjack_fees_by_player f on p.id=f.player_id
  ), breakdown as (
   select coalesce(sum(total),0) as attributed_units,
    coalesce(jsonb_agg(jsonb_build_object(
     'name',name,'active',active,'total',total/200.0,'since_reset',since_reset/200.0
    ) order by since_reset desc,total desc,lower(name)),'[]'::jsonb) as players
   from player_totals
  )
  select jsonb_build_object(
   'total', c.collected_units/200.0,
   'since_reset', (c.collected_units-c.reset_units)/200.0,
   'reset_at', c.reset_at,
   'unattributed', greatest(c.collected_units-b.attributed_units,0)/200.0,
   'players', b.players,
   'last_seven_days', (
    select coalesce(sum(fee_units),0)/200.0
    from casino_private.results
    where ended>=now()-interval '7 days' and fee_units>0
   )
  ) from casino_private.blackjack_fee_totals c cross join breakdown b where c.singleton
 );
end $$;

create function public.fc_reset_blackjack_fee_report() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform casino_private.require_admin();
 update casino_private.blackjack_fee_totals
 set reset_units=collected_units,reset_at=clock_timestamp()
 where singleton;

 update casino_private.blackjack_fees_by_player
 set reset_units=collected_units
 where reset_units<>collected_units;
end $$;

revoke all on function public.fc_reset_blackjack_fee_report() from public,anon;
grant execute on function public.fc_reset_blackjack_fee_report() to authenticated;

commit;
