begin;
create schema if not exists casino_private;
revoke all on schema casino_private from public, anon, authenticated;
create table casino_private.players (
  id uuid primary key references auth.users(id),
  display_name text not null check(length(display_name) between 1 and 40),
  balance_half_chips bigint not null check(balance_half_chips >= 0),
  active boolean not null default true,
  admin boolean not null default false
);
create table casino_private.invitations (
  digest bytea primary key,
  expires_at timestamptz not null,
  starting_chips integer not null check(starting_chips between 0 and 1000000),
  created_by uuid not null references casino_private.players,
  redeemed_by uuid references casino_private.players,
  revoked boolean not null default false
);
create table casino_private.agreements (
  player_id uuid references casino_private.players,
  version text not null,
  accepted_at timestamptz not null default now(),
  primary key(player_id,version)
);
alter table casino_private.players enable row level security;
alter table casino_private.invitations enable row level security;
alter table casino_private.agreements enable row level security;

create function public.fc_redeem(token text, player_name text, accepted boolean, agreement_version text)
returns void language plpgsql security definer set search_path='' as $$
declare invitation casino_private.invitations;
begin
  if auth.uid() is null or accepted is distinct from true or agreement_version is distinct from '1'
    or length(token) is distinct from 64 then raise exception 'Invitation or agreement invalid'; end if;
  select * into invitation from casino_private.invitations where digest=pg_catalog.sha256(convert_to(token,'UTF8'))
    and not revoked and redeemed_by is null and expires_at>clock_timestamp() for update;
  if not found then raise exception 'Invitation unavailable'; end if;
  insert into casino_private.players(id,display_name,balance_half_chips)
    values(auth.uid(),trim(player_name),2*invitation.starting_chips);
  insert into casino_private.agreements(player_id,version) values(auth.uid(),'1');
  update casino_private.invitations set redeemed_by=auth.uid() where digest=invitation.digest;
end $$;
revoke all on function public.fc_redeem(text,text,boolean,text) from public,anon;
grant execute on function public.fc_redeem(text,text,boolean,text) to authenticated;
commit;
