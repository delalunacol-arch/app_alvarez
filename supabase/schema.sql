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

-- 20261229000400_single_administrator.sql
begin;

-- Solo el operador configura la identidad en la instalación alojada.
create table raices_private.owner_config (
  singleton boolean primary key default true check (singleton),
  email text not null check (email=lower(btrim(email)) and position('@' in email)>1),
  household_name text not null,
  account_id uuid unique references auth.users(id) on delete restrict
);
alter table raices_private.owner_config enable row level security;
revoke all on raices_private.owner_config from public,anon,authenticated;

create function raices_private.check_admin() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.role='admin' and new.revoked_at is null then
    if not exists (
      select 1 from raices_private.owner_config c join auth.users u on u.id=c.account_id
      where u.id=new.user_id and lower(u.email)=c.email and u.email_confirmed_at is not null
    ) and (exists(select 1 from raices_private.owner_config) or current_setting('role') in ('authenticated','anon')) then
      raise exception using errcode='42501', message='Este hogar tiene un único administrador autorizado.';
    end if;
  end if;
  return new;
end;
$$;
create trigger enforce_admin before insert or update on public.family_memberships
for each row execute function raices_private.check_admin();

create function raices_private.activate_owner() returns void
language plpgsql security definer set search_path='' as $$
declare
  cfg raices_private.owner_config%rowtype;
  owner_id uuid;
  home_id uuid;
begin
  select * into cfg from raices_private.owner_config for update;
  if not found or cfg.account_id is not null then return; end if;
  select id into owner_id from auth.users where lower(email)=cfg.email and email_confirmed_at is not null;
  if owner_id is null then return; end if;
  if exists(select 1 from public.family_memberships where role='admin' and revoked_at is null and user_id<>owner_id) then
    raise exception 'Revisar administradores anteriores antes de activar el propietario.';
  end if;
  update raices_private.owner_config set account_id=owner_id;
  select family_id into home_id from public.family_memberships where user_id=owner_id and revoked_at is null;
  if found then
    if not exists (select 1 from public.family_memberships where user_id=owner_id and role='admin' and revoked_at is null) then
      raise exception 'La cuenta tiene otra membresía.';
    end if;
    return;
  end if;
  insert into public.families(name) values(cfg.household_name) returning id into home_id;
  insert into public.family_memberships(family_id,user_id,role) values(home_id,owner_id,'admin');
  insert into public.membership_audit(family_id,user_id,actor_id,new_role) values(home_id,owner_id,owner_id,'admin');
end;
$$;

create function raices_private.owner_auth_event() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from raices_private.owner_config where account_id=new.id
            and (email is distinct from lower(new.email) or new.email_confirmed_at is null)) then
    raise exception using errcode='42501', message='No se puede cambiar el correo del administrador.';
  end if;
  if new.email_confirmed_at is not null and exists(
    select 1 from raices_private.owner_config where email=lower(new.email) and account_id is null
  ) then perform raices_private.activate_owner(); end if;
  return new;
end;
$$;
create trigger raices_owner_auth after insert or update of email,email_confirmed_at on auth.users
for each row execute function raices_private.owner_auth_event();

revoke all on function raices_private.check_admin(),raices_private.activate_owner(),
raices_private.owner_auth_event() from public,anon,authenticated;
commit;

-- 20261229000500_family_circles.sql
begin;

-- Solo el propietario puede administrar más de una familia.
create unique index one_regular_household on public.family_memberships(user_id)
  where revoked_at is null and role <> 'admin';
drop index public.family_memberships_one_active;

alter table public.profiles add column avatar text not null default '12001'
  check (avatar ~ '^[0-4]{5}$');
grant update(avatar) on public.profiles to authenticated;

create table raices_private.group_codes (
  family_id uuid primary key references public.families(id) on delete cascade,
  code text not null unique default upper(left(replace(gen_random_uuid()::text,'-',''),16))
);
revoke all on raices_private.group_codes from public,anon,authenticated;
alter table raices_private.group_codes enable row level security;
insert into raices_private.group_codes(family_id) select id from public.families;

create function public.new_family(p_name text) returns uuid
language plpgsql security definer set search_path='' as $$
declare home uuid;
begin
  if not exists(select 1 from raices_private.owner_config where account_id=auth.uid()) then
    raise exception using errcode='42501',message='Solo el administrador puede crear grupos.';
  end if;
  if exists(select 1 from public.families where lower(name)=lower(btrim(p_name))) then
    raise exception using errcode='22023',message='Ya existe una familia con ese nombre.';
  end if;
  insert into public.families(name) values(btrim(p_name)) returning id into home;
  insert into public.family_memberships(family_id,user_id,role) values(home,auth.uid(),'admin');
  insert into public.membership_audit(family_id,user_id,actor_id,new_role) values(home,auth.uid(),auth.uid(),'admin');
  insert into raices_private.group_codes(family_id) values(home);
  return home;
end;
$$;

create function public.family_code(p_family_id uuid,p_rotate boolean default false) returns text
language plpgsql security definer set search_path='' as $$
begin
  perform 1 from public.families where id=p_family_id for update;
  if public.current_household_role(p_family_id) is distinct from 'admin' then
    raise exception using errcode='42501',message='Solo el administrador puede ver el código.';
  end if;
  insert into raices_private.group_codes(family_id) values(p_family_id) on conflict do nothing;
  if p_rotate then update raices_private.group_codes set code=default where family_id=p_family_id; end if;
  return (select code from raices_private.group_codes where family_id=p_family_id);
end;
$$;

-- El código compartido genera una solicitud individual. Las invitaciones anteriores siguen vigentes.
create or replace function public.request_household_access(p_token text) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  token text := upper(regexp_replace(p_token,'[[:space:]-]','','g'));
  home uuid;
  recipient text;
  issuer uuid;
  ticket uuid;
begin
  if length(token)<>16 then return public.redeem_household_invitation(p_token); end if;
  select lower(email) into recipient from auth.users where id=auth.uid() and email_confirmed_at is not null for update;
  if recipient is null then raise exception using errcode='42501',message='Confirma tu correo.'; end if;
  select f.id into home from public.families f join raices_private.group_codes g on g.family_id=f.id
    where g.code=token for update of f;
  if home is null or not exists(select 1 from raices_private.group_codes where code=token and family_id=home) then
    raise exception using errcode='22023',message='Código familiar incorrecto o reemplazado.';
  end if;
  if exists(select 1 from public.membership_requests where user_id=auth.uid() and family_id=home and status='pendiente') then
    return home;
  end if;
  if exists(select 1 from public.family_memberships where user_id=auth.uid() and revoked_at is null)
    or exists(select 1 from public.membership_requests where user_id=auth.uid() and status='pendiente') then
    raise exception using errcode='23505',message='Ya tienes un hogar o una solicitud pendiente.';
  end if;
  select user_id into strict issuer from public.family_memberships where family_id=home and role='admin' and revoked_at is null;
  insert into raices_private.family_invitations(family_id,recipient_email,token_digest,role,issued_by,expires_at,redeemed_by,redeemed_at)
    values(home,recipient,sha256(convert_to(gen_random_uuid()::text,'UTF8')),'familiar_principal',issuer,now(),auth.uid(),now())
    returning id into ticket;
  insert into public.membership_requests(invitation_id,family_id,user_id,email,role)
    values(ticket,home,auth.uid(),recipient,'familiar_principal');
  return home;
end;
$$;

create table public.chat_messages (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null,
  sender_id uuid not null default auth.uid(),
  body text not null check(char_length(btrim(body)) between 1 and 1500),
  created_at timestamptz not null default clock_timestamp(),
  foreign key(family_id,sender_id) references public.family_memberships(family_id,user_id)
);
create index chat_by_family on public.chat_messages(family_id,created_at desc);
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id),
  recipient_id uuid not null references auth.users(id),
  sender_id uuid not null references auth.users(id),
  kind text not null check(kind in ('mensaje','solicitud','aprobada','rechazada')),
  created_at timestamptz not null default clock_timestamp(),
  read_at timestamptz
);
create index alerts_by_person on public.notifications(recipient_id,created_at desc);
alter table public.chat_messages enable row level security;
alter table public.notifications enable row level security;
revoke all on public.chat_messages,public.notifications from public,anon,authenticated;
grant select on public.chat_messages,public.notifications to authenticated;
grant insert(family_id,body) on public.chat_messages to authenticated;
grant update(read_at) on public.notifications to authenticated;
create policy family_chat_read on public.chat_messages for select to authenticated
using (public.current_household_role(family_id) is not null);
create policy family_chat_write on public.chat_messages for insert to authenticated
with check (sender_id=auth.uid() and public.current_household_role(family_id) is not null);
create policy own_notifications on public.notifications for select to authenticated
using (recipient_id=auth.uid() and
  (kind in ('aprobada','rechazada') or (kind='mensaje' and public.current_household_role(family_id) is not null)
    or (kind='solicitud' and public.current_household_role(family_id)='admin')));
create policy mark_read on public.notifications for update to authenticated
using (recipient_id=auth.uid()) with check(recipient_id=auth.uid());

create function raices_private.send_alert() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='chat_messages' then
    insert into public.notifications(family_id,recipient_id,sender_id,kind)
    select new.family_id,user_id,new.sender_id,'mensaje' from public.family_memberships
      where family_id=new.family_id and revoked_at is null and user_id<>new.sender_id;
  elsif new.status='pendiente' then
    insert into public.notifications(family_id,recipient_id,sender_id,kind)
    select new.family_id,user_id,new.user_id,'solicitud' from public.family_memberships
      where family_id=new.family_id and revoked_at is null and role='admin';
  elsif new.status in ('aprobada','rechazada') then
    insert into public.notifications(family_id,recipient_id,sender_id,kind)
      values(new.family_id,new.user_id,new.decided_by,new.status);
  end if;
  return new;
end;
$$;
revoke all on function raices_private.send_alert() from public,anon,authenticated;
create trigger chat_alert after insert on public.chat_messages for each row execute function raices_private.send_alert();
create trigger request_alert after insert or update of status on public.membership_requests for each row execute function raices_private.send_alert();

-- Resolver el avatar vigente sin exponer el correo de Auth ni perfiles ajenos.
create function public.visible_avatars(p_ids uuid[]) returns table(user_id uuid,display_name text,avatar text)
language sql stable security definer set search_path='' as $$
 select p.user_id,coalesce(p.display_name,'Integrante'),p.avatar from public.profiles p
 where p.user_id=any(p_ids) and (p.user_id=auth.uid() or exists(
   select 1 from public.family_memberships m where m.user_id=p.user_id and m.revoked_at is null
    and public.current_household_role(m.family_id) is not null
 ) or exists(select 1 from public.notifications n where n.recipient_id=auth.uid() and n.sender_id=p.user_id
    and (n.kind in ('aprobada','rechazada') or (n.kind='solicitud' and public.current_household_role(n.family_id)='admin'))))
$$;

revoke all on function public.new_family(text),public.family_code(uuid,boolean),public.visible_avatars(uuid[]) from public,anon,authenticated;
grant execute on function public.new_family(text),public.family_code(uuid,boolean),public.visible_avatars(uuid[]) to authenticated;
do $$begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime' and not puballtables) then
   alter publication supabase_realtime add table public.chat_messages,public.notifications;
 end if;
end;$$;
commit;
