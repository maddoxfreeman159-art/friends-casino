create function public.fc_admin_players() returns jsonb language plpgsql security definer set search_path='' as $$
begin perform casino_private.require_admin();return (select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',display_name,'chips',balance_half_chips/2.0) order by display_name),'[]') from casino_private.players);end $$;
revoke all on function public.fc_admin_players() from public,anon;
grant execute on function public.fc_admin_players() to authenticated;
