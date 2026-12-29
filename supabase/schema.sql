-- 20261229000100_households_and_memberships.sql
begin;

create schema raices_private;
revoke all on schema raices_private from public, anon, authenticated;

create type public.household_role as enum ('admin', 'familiar_principal', 'familiar_secundario');

create table public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text check (char_length(btrim(display_name)) between 1 and 80),
  created_at timestamptz not null default now()
);

create table public.families (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 100),
  created_at timestamptz not null default now()
);

create table public.family_memberships (
  family_id uuid not null references public.families(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role public.household_role not null,
  joined_at timestamptz not null default now(),
  revoked_at timestamptz,
  primary key (family_id, user_id)
);

create unique index family_memberships_one_active
  on public.family_memberships (user_id) where revoked_at is null;

create table raices_private.family_invitations (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id) on delete restrict,
  recipient_email text not null,
  token_digest bytea not null unique,
  role public.household_role not null check (role <> 'admin'),
  issued_by uuid not null references auth.users(id) on delete restrict,
  expires_at timestamptz not null,
  redeemed_by uuid references auth.users(id) on delete restrict,
  redeemed_at timestamptz,
  revoked_at timestamptz,
  check ((redeemed_by is null) = (redeemed_at is null))
);

create table public.membership_audit (
  id bigint generated always as identity primary key,
  family_id uuid not null references public.families(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  actor_id uuid not null references auth.users(id) on delete restrict,
  old_role public.household_role,
  new_role public.household_role,
  occurred_at timestamptz not null default now(),
  check (old_role is not null or new_role is not null)
);

create index membership_audit_family_time on public.membership_audit (family_id, occurred_at desc);

create function raices_private.create_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (user_id) values (new.id) on conflict (user_id) do nothing;
  return new;
end;
$$;

revoke all on function raices_private.create_profile() from public;

create trigger raices_create_profile after insert on auth.users
for each row execute function raices_private.create_profile();

insert into public.profiles (user_id)
select id from auth.users on conflict (user_id) do nothing;

create function public.current_household_role(p_family_id uuid)
returns public.household_role
language sql
stable
security definer
set search_path = ''
as $$
  select m.role
  from public.family_memberships as m
  where m.family_id = p_family_id and m.user_id = (select auth.uid())
    and m.revoked_at is null
$$;

revoke all on function public.current_household_role(uuid) from public, anon, authenticated;
grant execute on function public.current_household_role(uuid) to authenticated;

alter table public.profiles enable row level security;
alter table public.families enable row level security;
alter table public.family_memberships enable row level security;
alter table public.membership_audit enable row level security;
alter table raices_private.family_invitations enable row level security;

revoke all on public.profiles, public.families, public.family_memberships,
  public.membership_audit, raices_private.family_invitations from public, anon, authenticated;
grant select on public.profiles, public.families, public.family_memberships,
  public.membership_audit to authenticated;
grant update (display_name) on public.profiles to authenticated;

create policy profile_owner_read on public.profiles for select to authenticated
using (user_id = (select auth.uid()));

create policy profile_owner_update on public.profiles for update to authenticated
using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create policy family_member_read on public.families for select to authenticated
using (public.current_household_role(id) is not null);

create policy membership_owner_or_admin_read on public.family_memberships for select to authenticated
using (
  (user_id = (select auth.uid()) and revoked_at is null)
  or public.current_household_role(family_id) = 'admin'
);

create policy membership_admin_audit_read on public.membership_audit for select to authenticated
using (public.current_household_role(family_id) = 'admin');

create function public.issue_household_invitation(
  p_family_id uuid,
  p_email text,
  p_role public.household_role
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  recipient text := lower(btrim(p_email));
  token text;
begin
  perform 1 from public.families where id = p_family_id for update;
  if public.current_household_role(p_family_id) is distinct from 'admin' then
    raise exception using errcode = '42501', message = 'Solo un administrador puede invitar a este hogar.';
  end if;
  if p_role is null or p_role = 'admin'
     or recipient is null or char_length(recipient) > 254 or strpos(recipient, '@') < 2 then
    raise exception using errcode = '22023', message = 'Indica un correo y un rol de miembro o invitado.';
  end if;

  update raices_private.family_invitations
  set revoked_at = clock_timestamp()
  where family_id = p_family_id and recipient_email = recipient
    and redeemed_at is null and revoked_at is null;

  token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into raices_private.family_invitations (
    family_id, recipient_email, token_digest, role, issued_by, expires_at
  )
  values (
    p_family_id, recipient, sha256(convert_to(token, 'UTF8')), p_role, auth.uid(),
    clock_timestamp() + interval '72 hours'
  );
  return token;
end;
$$;

create function public.redeem_household_invitation(p_token text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  normalized_token text := lower(btrim(p_token));
  recipient text;
  invitation raices_private.family_invitations%rowtype;
  previous_role public.household_role;
begin
  if caller is null or normalized_token is null or normalized_token !~ '^[a-f0-9]{64}$' then
    raise exception using errcode = '22023', message = 'El código de invitación no es válido.';
  end if;

  -- Serialize redemption attempts by the same account even across different households.
  select lower(email) into recipient from auth.users
  where id = caller and email_confirmed_at is not null for update;
  if recipient is null then
    raise exception using errcode = '42501', message = 'Confirma tu correo antes de usar la invitación.';
  end if;

  select * into invitation from raices_private.family_invitations
  where token_digest = sha256(convert_to(normalized_token, 'UTF8'));
  if not found or invitation.recipient_email <> recipient then
    raise exception using errcode = '22023', message = 'El código de invitación no es válido para esta cuenta.';
  end if;

  perform 1 from public.families where id = invitation.family_id for update;
  select * into strict invitation from raices_private.family_invitations
  where token_digest = sha256(convert_to(normalized_token, 'UTF8')) for update;

  if invitation.revoked_at is not null then
    raise exception using errcode = '22023', message = 'Este código fue revocado.';
  end if;
  if invitation.redeemed_at is not null then
    if invitation.redeemed_by = caller and public.current_household_role(invitation.family_id) is not null then
      return invitation.family_id;
    end if;
    raise exception using errcode = '22023', message = 'Este código ya fue utilizado.';
  end if;
  if invitation.expires_at <= clock_timestamp() then
    raise exception using errcode = '22023', message = 'Este código venció.';
  end if;
  if exists (select 1 from public.family_memberships where user_id = caller and revoked_at is null) then
    raise exception using errcode = '23505', message = 'Ya perteneces a un hogar.';
  end if;

  if not exists (
       select 1 from public.family_memberships
       where family_id = invitation.family_id and user_id = invitation.issued_by
         and role = 'admin' and revoked_at is null
     ) then
    raise exception using errcode = '42501', message = 'Pide una invitación nueva al administrador del hogar.';
  end if;
  select role into previous_role from public.family_memberships
  where family_id = invitation.family_id and user_id = caller;

  insert into public.family_memberships (family_id, user_id, role)
  values (invitation.family_id, caller, invitation.role)
  on conflict (family_id, user_id) do update
    set role = excluded.role, joined_at = excluded.joined_at, revoked_at = null;

  update raices_private.family_invitations
  set redeemed_by = caller, redeemed_at = clock_timestamp()
  where id = invitation.id;

  insert into public.membership_audit (family_id, user_id, actor_id, old_role, new_role)
  values (invitation.family_id, caller, invitation.issued_by, previous_role, invitation.role);

  return invitation.family_id;
end;
$$;

create function public.set_household_member_role(
  p_family_id uuid,
  p_user_id uuid,
  p_new_role public.household_role
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  previous_role public.household_role;
begin
  perform 1 from public.families where id = p_family_id for update;

  if public.current_household_role(p_family_id) is distinct from 'admin' then
    raise exception using errcode = '42501', message = 'Solo un administrador puede gestionar este hogar.';
  end if;

  select role into previous_role
  from public.family_memberships where family_id = p_family_id and user_id = p_user_id
    and revoked_at is null for update;

  if not found then
    raise exception using errcode = '22023', message = 'La membresía ya no está activa.';
  end if;
  if previous_role = p_new_role then
    return;
  end if;
  if previous_role = 'admin' and p_new_role is distinct from 'admin'
     and not exists (
       select 1 from public.family_memberships where family_id = p_family_id and user_id <> p_user_id
         and revoked_at is null and role = 'admin'
     ) then
    raise exception using errcode = '23514', message = 'El hogar debe conservar al menos un administrador.';
  end if;

  update public.family_memberships
  set role = coalesce(p_new_role, previous_role),
      revoked_at = case when p_new_role is null then clock_timestamp() end
  where family_id = p_family_id and user_id = p_user_id;

  if p_new_role is null then
    update raices_private.family_invitations
    set revoked_at = clock_timestamp()
    where family_id = p_family_id
      and recipient_email = (select lower(email) from auth.users where id = p_user_id)
      and redeemed_at is null and revoked_at is null;
  end if;

  insert into public.membership_audit (family_id, user_id, actor_id, old_role, new_role)
  values (p_family_id, p_user_id, auth.uid(), previous_role, p_new_role);
end;
$$;

revoke all on function public.issue_household_invitation(uuid, text, public.household_role),
  public.redeem_household_invitation(text),
  public.set_household_member_role(uuid, uuid, public.household_role)
  from public, anon, authenticated;

grant execute on function public.issue_household_invitation(uuid, text, public.household_role),
  public.redeem_household_invitation(text),
  public.set_household_member_role(uuid, uuid, public.household_role) to authenticated;

commit;

-- 20261229000200_personal_transactions.sql
begin;

create type public.personal_transaction_kind as enum ('ingreso', 'gasto');

create table public.personal_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete restrict,
  operation_id uuid not null,
  kind public.personal_transaction_kind not null,
  amount_cop bigint not null check (amount_cop between 1 and 9007199254740991),
  transaction_date date not null default (now() at time zone 'America/Bogota')::date,
  concept text not null check (char_length(btrim(concept)) between 1 and 160),
  created_at timestamptz not null default now(),
  unique (user_id, operation_id)
);

create index personal_transactions_owner_date on public.personal_transactions
  (user_id, transaction_date desc, id);

alter table public.personal_transactions enable row level security;
revoke all on public.personal_transactions from public, anon, authenticated;
grant select, delete on public.personal_transactions to authenticated;
grant insert (operation_id, kind, amount_cop, transaction_date, concept),
  update (kind, amount_cop, transaction_date, concept)
  on public.personal_transactions to authenticated;

create policy personal_transactions_owner_select on public.personal_transactions
  for select to authenticated using (user_id = (select auth.uid()));
create policy personal_transactions_owner_insert on public.personal_transactions
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy personal_transactions_owner_update on public.personal_transactions
  for update to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
create policy personal_transactions_owner_delete on public.personal_transactions
  for delete to authenticated using (user_id = (select auth.uid()));

commit;

-- 20261229000300_membership_requests.sql
begin;

create table public.membership_requests (
  id uuid primary key default gen_random_uuid(),
  invitation_id uuid not null unique references raices_private.family_invitations(id),
  family_id uuid not null references public.families(id),
  user_id uuid not null references auth.users(id),
  email text not null,
  role public.household_role not null check (role <> 'admin'),
  status text not null default 'pendiente' check (status in ('pendiente','aprobada','rechazada','cancelada')),
  requested_at timestamptz not null default clock_timestamp(),
  decided_at timestamptz,
  decided_by uuid references auth.users(id),
  check ((status = 'pendiente') = (decided_at is null)),
  check ((decided_by is null) = (decided_at is null))
);
create unique index one_pending_membership on public.membership_requests(user_id) where status='pendiente';
create index membership_inbox on public.membership_requests(family_id,status,requested_at);
create index membership_activity on public.membership_requests(user_id,requested_at desc);
alter table public.membership_requests enable row level security;
revoke all on public.membership_requests from public,anon,authenticated;
grant select (id,family_id,user_id,email,role,status,requested_at,decided_at)
  on public.membership_requests to authenticated;
create policy request_visibility on public.membership_requests for select to authenticated
using (user_id = (select auth.uid()) or public.current_household_role(family_id) = 'admin');

-- El canje solo consume el código. Ni siquiera los clientes antiguos activan una membresía.
create or replace function public.redeem_household_invitation(p_token text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  recipient text;
  inv raices_private.family_invitations%rowtype;
begin
  select lower(email) into recipient from auth.users
    where id=caller and email_confirmed_at is not null for update;
  if recipient is null then
    raise exception using errcode='42501',message='Confirma tu correo antes de usar la invitación.';
  end if;
  select * into inv from raices_private.family_invitations
    where token_digest=sha256(convert_to(lower(btrim(p_token)),'UTF8'))
      and recipient_email=recipient;
  if not found then
    raise exception using errcode='22023',message='Código no válido para esta cuenta.';
  end if;
  perform 1 from public.families where id=inv.family_id for update;
  select * into strict inv from raices_private.family_invitations where id=inv.id for update;
  if inv.redeemed_by=caller and exists (
    select 1 from public.membership_requests where invitation_id=inv.id and status='pendiente'
  ) then return inv.family_id; end if;
  if inv.revoked_at is not null or inv.redeemed_at is not null or inv.expires_at<=clock_timestamp() then
    raise exception using errcode='22023',message='El código ya se usó, venció o fue revocado.';
  end if;
  if not exists (select 1 from public.family_memberships where family_id=inv.family_id
      and user_id=inv.issued_by and role='admin' and revoked_at is null) then
    raise exception using errcode='42501',message='Pide una nueva invitación al administrador.';
  end if;
  if exists (select 1 from public.family_memberships where user_id=caller and revoked_at is null)
    or exists (select 1 from public.membership_requests where user_id=caller and status='pendiente') then
    raise exception using errcode='23505',message='Ya tienes un hogar o una solicitud pendiente.';
  end if;
  insert into public.membership_requests(invitation_id,family_id,user_id,email,role)
    values(inv.id,inv.family_id,caller,recipient,inv.role);
  update raices_private.family_invitations set redeemed_by=caller,redeemed_at=clock_timestamp() where id=inv.id;
  return inv.family_id;
end;
$$;

-- Punto de entrada exclusivo de la app nueva. Falla sin otorgar acceso si falta esta migración.
create function public.request_household_access(p_token text) returns uuid
language sql security invoker set search_path = '' as $$
  select public.redeem_household_invitation(p_token)
$$;

create function public.decide_membership_request(p_request_id uuid,p_decision text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  req public.membership_requests%rowtype;
  actor uuid := auth.uid();
  confirmed_email text;
begin
  select * into req from public.membership_requests where id=p_request_id;
  if actor is null or not found or p_decision is null or not (
    (p_decision='cancelada' and actor=req.user_id) or
    (p_decision in ('aprobada','rechazada') and actor<>req.user_id
      and public.current_household_role(req.family_id) is not distinct from 'admin')
  ) then
    raise exception using errcode='42501',message='No puedes resolver esta solicitud.';
  end if;
  -- Conserva el orden de bloqueo del canje y vuelve a validar al decisor.
  select lower(email) into confirmed_email from auth.users
    where id=req.user_id and email_confirmed_at is not null for update;
  perform 1 from public.families where id=req.family_id for update;
  if p_decision<>'cancelada' and public.current_household_role(req.family_id) is distinct from 'admin' then
    raise exception using errcode='42501',message='Ya no administras este hogar.';
  end if;
  select * into strict req from public.membership_requests where id=p_request_id for update;
  if req.status<>'pendiente' then
    if req.status=p_decision and req.decided_by=actor then return; end if;
    raise exception using errcode='22023',message='La solicitud ya fue resuelta. Actualiza el panel.';
  end if;
  if p_decision='aprobada' then
    if confirmed_email is distinct from req.email then
      raise exception using errcode='22023',message='El correo cambió. Rechaza la solicitud y emite otra invitación.';
    end if;
    if exists (select 1 from public.family_memberships where user_id=req.user_id and revoked_at is null) then
      raise exception using errcode='23505',message='La persona ya pertenece a un hogar.';
    end if;
    insert into public.family_memberships(family_id,user_id,role)
      values(req.family_id,req.user_id,req.role)
      on conflict(family_id,user_id) do update set role=excluded.role,joined_at=clock_timestamp(),revoked_at=null;
    insert into public.membership_audit(family_id,user_id,actor_id,new_role)
      values(req.family_id,req.user_id,actor,req.role);
  end if;
  update public.membership_requests set status=p_decision,decided_by=actor,decided_at=clock_timestamp()
    where id=req.id;
end;
$$;

create function public.household_directory(p_family_id uuid)
returns table(user_id uuid,display_name text,role public.household_role)
language sql stable security definer set search_path = '' as $$
  select m.user_id,coalesce(p.display_name,
    case when public.current_household_role(p_family_id)='admin' then u.email end,
    'Integrante ' || left(m.user_id::text,6)),m.role
  from public.family_memberships m join auth.users u on u.id=m.user_id
  left join public.profiles p on p.user_id=m.user_id
  where m.family_id=p_family_id and m.revoked_at is null
    and public.current_household_role(p_family_id) is not null
  order by m.joined_at
$$;
revoke all on function public.request_household_access(text),public.decide_membership_request(uuid,text),
  public.household_directory(uuid) from public,anon,authenticated;
grant execute on function public.request_household_access(text),public.decide_membership_request(uuid,text),
  public.household_directory(uuid) to authenticated;
commit;
