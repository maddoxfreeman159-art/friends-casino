create function public.fc_member_profit_loss() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from casino_private.players where id=auth.uid() and active and admin) then
  raise exception 'Administrator access required';
 end if;

 return (
  with totals as (
   select x.player_id, count(*) as rounds,
    sum(x.net_units) filter (where r.game='blackjack') as blackjack_units,
    sum(x.net_units) filter (where r.game='roulette') as roulette_units,
    sum(x.net_units) as total_units
   from casino_private.results x
   join casino_private.rooms r on r.id=x.room_id
   where x.ended>=now()-interval '7 days'
   group by x.player_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
   'name',p.display_name,'active',p.active,'rounds',coalesce(t.rounds,0),
   'blackjack',coalesce(t.blackjack_units,0)/2.0,'roulette',coalesce(t.roulette_units,0)/2.0,
   'total',coalesce(t.total_units,0)/2.0
  ) order by lower(p.display_name),p.id),'[]'::jsonb)
  from casino_private.players p left join totals t on t.player_id=p.id
 );
end $$;
revoke all on function public.fc_member_profit_loss() from public,anon;
grant execute on function public.fc_member_profit_loss() to authenticated;
