begin;
create table casino_private.chip_adjustments (
  request_id uuid primary key,
  actor uuid not null references casino_private.players,
  player_id uuid not null references casino_private.players,
  before_units bigint not null,
  after_units bigint not null check(after_units >= 0),
  mode text not null,
  amount integer not null,
  reason text not null,
  created_at timestamptz not null default now()
);
alter table casino_private.chip_adjustments enable row level security;

create function casino_private.require_admin() returns uuid
language plpgsql security definer set search_path='' as $$
declare actor uuid;
begin
  select id into actor from casino_private.players where id=auth.uid() and active and admin for share;
  if actor is null then raise exception 'Administrator access required'; end if;
  return actor;
end $$;

create function public.fc_chip_adjust(request_id uuid, player_id uuid, mode text, amount integer, reason text)
returns bigint language plpgsql security definer set search_path='' as $$
declare
  actor_id uuid := casino_private.require_admin();
  prior bigint;
  result bigint;
  receipt casino_private.chip_adjustments;
begin
  if request_id is null or amount is null or mode is null or mode not in ('add','remove','reset')
    or amount not between 0 and 1000000 or coalesce(length(trim(reason)),0) not between 1 and 240
    then raise exception 'Invalid adjustment'; end if;
  perform pg_advisory_xact_lock(hashtextextended(request_id::text,0));
  select a.* into receipt from casino_private.chip_adjustments a where a.request_id=$1;
  if found then
    if (receipt.actor,receipt.player_id,receipt.mode,receipt.amount,receipt.reason)
      is distinct from (actor_id,$2,$3,$4,trim($5)) then raise exception 'Request already used'; end if;
    return receipt.after_units;
  end if;
  select p.balance_half_chips into strict prior from casino_private.players p where p.id=$2 for update;
  result := case mode when 'reset' then amount*2 when 'add' then prior+amount*2 else prior-amount*2 end;
  if result < 0 then raise exception 'Insufficient chips'; end if;
  update casino_private.players p set balance_half_chips=result where p.id=$2;
  insert into casino_private.chip_adjustments values($1,actor_id,$2,prior,result,$3,$4,trim($5),now());
  return result;
end $$;

create function public.fc_issue_invitation(expires_at timestamptz, starting_chips integer) returns text
language plpgsql security definer set search_path='' as $$
declare
  actor uuid := casino_private.require_admin();
  token text := replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','');
begin
  if expires_at is null or expires_at<=clock_timestamp() or starting_chips is null
    or starting_chips not between 0 and 1000000 then raise exception 'Invalid invitation'; end if;
  insert into casino_private.invitations(digest,expires_at,starting_chips,created_by)
    values(sha256(convert_to(token,'UTF8')),expires_at,starting_chips,actor);
  return token;
end $$;

revoke all on function casino_private.require_admin() from public,anon,authenticated;
revoke all on function public.fc_chip_adjust(uuid,uuid,text,integer,text),public.fc_issue_invitation(timestamptz,integer) from public,anon;
grant execute on function public.fc_chip_adjust(uuid,uuid,text,integer,text),public.fc_issue_invitation(timestamptz,integer) to authenticated;
commit;
