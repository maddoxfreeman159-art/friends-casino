create index fc_chip_adjustments_created on casino_private.chip_adjustments(created_at desc);

create or replace function public.fc_chip_adjust(request_id uuid, player_id uuid, mode text, amount integer, reason text default null)
returns bigint language plpgsql security definer set search_path='' as $$
declare
  actor_id uuid := casino_private.require_admin();
  clean_reason text:=coalesce(trim(reason),'');
  prior bigint;
  result bigint;
  receipt casino_private.chip_adjustments;
begin
  if request_id is null or amount is null or mode is null or mode not in ('add','remove','reset')
    or amount not between 0 and 1000000 or length(clean_reason)>240 or (mode='reset' and clean_reason='')
    then raise exception 'Invalid adjustment'; end if;
  perform pg_advisory_xact_lock(hashtextextended(request_id::text,0));
  select a.* into receipt from casino_private.chip_adjustments a where a.request_id=$1;
  if found then
    if (receipt.actor,receipt.player_id,receipt.mode,receipt.amount,receipt.reason)
      is distinct from (actor_id,$2,$3,$4,clean_reason) then raise exception 'Request already used'; end if;
    return receipt.after_units;
  end if;
  select p.balance_half_chips into strict prior from casino_private.players p where p.id=$2 for update;
  result := case mode when 'reset' then amount::bigint*200 when 'add' then prior+amount::bigint*200 else prior-amount::bigint*200 end;
  if result < 0 then raise exception 'Insufficient chips'; end if;
  update casino_private.players p set balance_half_chips=result where p.id=$2;
  insert into casino_private.chip_adjustments values($1,actor_id,$2,prior,result,$3,$4,clean_reason,now());
  return result;
end $$;

create or replace function public.fc_chip_activity(page_no integer default 0) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from casino_private.players where id=auth.uid() and active and admin) then raise exception 'Administrator access required';end if;
 if page_no is null or page_no<0 or page_no>10000 then raise exception 'Invalid history page';end if;
 return (
  select coalesce(jsonb_agg(to_jsonb(activity) order by at desc,event_id desc),'[]'::jsonb) from (
   select * from (
    select c.created_at as at,c.request_id::text as event_id,p.display_name as player,'cash_out' as kind,
           null::text as game,null::text as table_name,c.units/200.0 as chips,null::numeric as wager,null::numeric as net,null::numeric as fee, null::text as actor, null::text as mode,
           null::numeric as before_balance,null::numeric as after_balance,null::text as reason
    from casino_private.play_chip_cashouts c join casino_private.players p on p.id=c.player_id
    where c.created_at>=now()-interval '7 days'
    union all
    select x.ended,x.room_id::text||':'||x.round_no||':'||x.player_id,p.display_name,'round',
           r.game,r.name,x.payout_units/200.0,x.wager_units/200.0,x.net_units/200.0,x.fee_units/200.0,null,null,null,null,null
    from casino_private.results x join casino_private.players p on p.id=x.player_id
    join casino_private.rooms r on r.id=x.room_id
    where x.ended>=now()-interval '7 days'
    union all
    select a.created_at,'adjust:'||a.request_id,p.display_name,'adjustment',
           null,null,abs(a.after_units-a.before_units)/200.0,null,null,null,
           admin.display_name,a.mode,a.before_units/200.0,a.after_units/200.0,nullif(a.reason,'')
    from casino_private.chip_adjustments a
    join casino_private.players p on p.id=a.player_id
    join casino_private.players admin on admin.id=a.actor
    where a.created_at>=now()-interval '7 days'
   ) events order by at desc,event_id desc limit 51 offset page_no*50
  ) activity
 );
end $$;

