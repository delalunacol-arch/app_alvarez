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

-- 20261229000600_household_operations.sql
begin;
create table public.activities(
 id uuid primary key default gen_random_uuid(), family_id uuid not null references public.families,
 creator uuid not null default auth.uid() references auth.users, kind text not null check(kind in ('evento','compra','servicio')),
 title text not null check(length(trim(title)) between 1 and 140), due date not null default current_date,
 recurrence text not null default 'ninguna' check(recurrence in ('ninguna','mensual','semanal')),
 target bigint not null default 0 check(target>=0), collected bigint not null default 0, done boolean not null default false,
 photo text, created_at timestamptz not null default now());
alter table public.activities add column picked boolean not null default false;
create function public.pick_item(p_id uuid,p_picked boolean) returns void language plpgsql security definer set search_path='' as $$begin
 update public.activities set picked=p_picked where id=p_id and kind='compra' and not done and public.current_household_role(family_id) is not null;
 if not found then raise exception 'Producto no disponible';end if;
end;$$;
revoke all on function public.pick_item(uuid,boolean) from public,anon;grant execute on function public.pick_item(uuid,boolean) to authenticated;
create table public.household_movements(
 id uuid primary key, family_id uuid not null references public.families, author uuid not null references auth.users,
 kind text not null check(kind in ('ingreso','aporte','gasto')), amount bigint not null check(amount between 1 and 9007199254740991),
 category text not null check(category in ('Mercado','Servicios','Transporte','Salud','Hogar','Emergencia','Otros')),
 concept text not null check(length(trim(concept)) between 1 and 160), day date not null, voided boolean default false not null,
 pocket boolean not null default false, activity_id uuid references public.activities, version integer not null default 1);
create index household_month on public.household_movements(family_id,day);
create table public.event_contributions(id uuid primary key,family_id uuid not null references public.families,activity_id uuid not null references public.activities,
 author uuid not null references auth.users,amount bigint not null check(amount between 1 and 9007199254740991),day date not null);
create table public.receipts(id uuid primary key,family_id uuid not null references public.families,author uuid not null references auth.users,
 path text unique, bytes integer not null check(bytes between 1 and 358400), evidence_type text not null check(evidence_type in ('factura_oficial','evidencia_alternativa')),
 note text,hold_evidence boolean not null default false,evidence_expires_at timestamptz not null,purged_at timestamptz,claim_at timestamptz,
 check(evidence_type='factura_oficial' or length(trim(coalesce(note,'')))>0));
create table public.family_plans(id uuid primary key default gen_random_uuid(),family_id uuid not null references public.families,
 period date not null,category text not null,limit_cop bigint not null check(limit_cop>0),saved bigint not null default 0 check(saved>=0),unique(family_id,period,category));
create table public.finance_audit(id uuid primary key default gen_random_uuid(),family_id uuid not null references public.families,actor uuid not null default auth.uid(),
 reason text not null,previous jsonb,current_value jsonb,created_at timestamptz not null default clock_timestamp());
create table public.monthly_archives(id uuid primary key default gen_random_uuid(),family_id uuid not null references public.families,period date not null,
 format text not null check(format in ('PDF','XLSX')),actor uuid not null default auth.uid(), created_at timestamptz not null default clock_timestamp(),images integer not null check(images>=0));
do $$declare t text;begin
 foreach t in array array['activities','household_movements','event_contributions','receipts','family_plans','finance_audit','monthly_archives'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select on public.%I to authenticated',t);
 end loop;
end;$$;
create policy shared on public.activities for select using(public.current_household_role(family_id) is not null);
grant insert(family_id,kind,title,due,recurrence,target,photo) on public.activities to authenticated;
create policy create_activity on public.activities for insert with check(public.current_household_role(family_id) is not null and creator=auth.uid());
create policy ledger on public.household_movements for select using(public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy evidence on public.receipts for select using(public.current_household_role(family_id)='admin' or (author=auth.uid() and (public.current_household_role(family_id) in ('admin','familiar_principal') or (public.current_household_role(family_id)='familiar_secundario' and exists(select from public.event_contributions e where e.id=receipts.id)))));
create policy contributions on public.event_contributions for select using(public.current_household_role(family_id)='admin' or (public.current_household_role(family_id) is not null and author=auth.uid()));
create policy planning on public.family_plans for select using(public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy edit_plan on public.family_plans for all using(public.current_household_role(family_id)='admin') with check(public.current_household_role(family_id)='admin');
grant insert(family_id,period,category,limit_cop,saved),update(family_id,period,category,limit_cop,saved) on public.family_plans to authenticated;
create policy audit on public.finance_audit for select using(public.current_household_role(family_id)='admin');
create policy archives on public.monthly_archives for select using(public.current_household_role(family_id)='admin');
create policy export on public.monthly_archives for insert with check(public.current_household_role(family_id)='admin' and actor=auth.uid());
grant insert(family_id,period,format,images) on public.monthly_archives to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values
 ('raices-evidence','raices-evidence',false,358400,array['image/jpeg']),('raices-events','raices-events',false,358400,array['image/jpeg']);
create policy family_upload on storage.objects for insert to authenticated with check(
 bucket_id in ('raices-evidence','raices-events') and split_part(name,'/',2)=auth.uid()::text and public.current_household_role(split_part(name,'/',1)::uuid) is not null);
create policy family_image on storage.objects for select to authenticated using(
 (bucket_id='raices-events' and public.current_household_role(split_part(name,'/',1)::uuid) is not null)
 or (bucket_id='raices-evidence' and exists(select from public.receipts r where r.path=name)));
create function public.record_operation(p_id uuid,p_family uuid,p_kind text,p_amount bigint,p_category text,p_concept text,p_evidence text,p_note text,p_pocket boolean default false,p_activity uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); role_name text:=public.current_household_role(p_family); d date:=(now() at time zone 'America/Bogota')::date;
 obj text:=p_family::text||'/'||uid::text||'/'||p_id::text||'.jpg'; n int; activity public.activities%rowtype;
begin
 if role_name is null or (role_name='familiar_secundario' and p_kind<>'evento') then raise exception 'Acceso denegado';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 if exists(select from public.receipts where id=p_id and author=uid and family_id=p_family) then return;end if;
 select (metadata->>'size')::integer into strict n from storage.objects where bucket_id='raices-evidence' and name=obj and metadata->>'mimetype'='image/jpeg';
 if p_activity is not null then
 select * into strict activity from public.activities where id=p_activity and family_id=p_family and not done for update;
 if (activity.kind='evento' and p_kind<>'evento') or (activity.kind<>'evento' and p_kind<>'gasto') then raise exception 'Operación incompatible';end if;
 end if;
 insert into public.receipts(id,family_id,author,path,bytes,evidence_type,note,evidence_expires_at) values(p_id,p_family,uid,obj,n,p_evidence,p_note,(date_trunc('month',d::timestamp)+interval '1 month 7 days') at time zone 'America/Bogota');
 if p_kind='evento' then
 if activity.kind is distinct from 'evento' or p_pocket then raise exception 'Selecciona un evento';end if;
 insert into public.event_contributions values(p_id,p_family,p_activity,uid,p_amount,d);
 update public.activities set collected=collected+p_amount,done=target>0 and collected+p_amount>=target where id=p_activity;
 insert into public.notifications(family_id,recipient_id,sender_id,kind) select p_family,user_id,uid,'evento' from public.family_memberships where family_id=p_family and revoked_at is null and role in ('admin','familiar_principal') and user_id<>uid;
 else
 insert into public.household_movements(id,family_id,author,kind,amount,category,concept,day,pocket,activity_id) values(p_id,p_family,uid,p_kind,p_amount,p_category,p_concept,d,p_pocket,p_activity);
 if p_pocket then
 if p_kind<>'aporte' then raise exception 'Debe ser aporte';end if;
 insert into public.personal_transactions(user_id,operation_id,kind,amount_cop,concept) values(uid,p_id,'gasto',p_amount,'Aporte al hogar');
 end if;
 if p_activity is not null then
 update public.activities set done=true where id=p_activity;
 if activity.recurrence<>'ninguna' then
 insert into public.activities(family_id,creator,kind,title,due,recurrence) values(p_family,uid,activity.kind,activity.title,(activity.due+case when activity.recurrence='mensual' then interval '1 month' else interval '7 days' end)::date,activity.recurrence);
 end if;end if;
 end if;
end;$$;
create function public.correct_operation(p_id uuid,p_version int,p_amount bigint,p_concept text,p_void boolean,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare old public.household_movements%rowtype; updated public.household_movements%rowtype;begin
 select * into strict old from public.household_movements where id=p_id for update;
 if public.current_household_role(old.family_id) is distinct from 'admin' or old.version<>p_version or old.voided or length(trim(coalesce(p_reason,'')))=0 or (old.pocket and (p_void or p_amount<>old.amount)) then raise exception 'Corrección no autorizada o versión anterior';end if;
 update public.household_movements set amount=p_amount,concept=p_concept,voided=p_void,version=version+1 where id=p_id returning * into updated;
 insert into public.finance_audit(family_id,reason,previous,current_value) values(old.family_id,p_reason,to_jsonb(old),to_jsonb(updated));
 end;$$;
create function public.hold_receipt(p_id uuid,p_hold boolean,p_reason text) returns void language plpgsql security definer set search_path='' as $$
declare r public.receipts%rowtype;begin
 select * into strict r from public.receipts where id=p_id for update;
 if public.current_household_role(r.family_id) is distinct from 'admin' or r.path is null or r.claim_at is not null or length(trim(coalesce(p_reason,'')))=0 then raise exception 'Retención no disponible';end if;
 update public.receipts set hold_evidence=p_hold where id=p_id;
 insert into public.finance_audit(family_id,reason,previous,current_value) values(r.family_id,p_reason,jsonb_build_object('id',p_id,'hold',r.hold_evidence),jsonb_build_object('hold',p_hold));
end;$$;
do $$declare f regprocedure;begin for f in select oid::regprocedure from pg_proc where pronamespace='public'::regnamespace and proname in ('record_operation','correct_operation','hold_receipt') loop
 execute format('revoke all on function %s from public,anon',f);execute format('grant execute on function %s to authenticated',f);end loop;end;$$;
alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add check(kind in ('mensaje','solicitud','aprobada','rechazada','alarma','evento'));
create policy activity_notice on public.notifications for select using(recipient_id=auth.uid() and ((kind='alarma' and public.current_household_role(family_id) is not null) or (kind='evento' and public.current_household_role(family_id) in ('admin','familiar_principal'))));
do $$begin if exists(select from pg_publication where pubname='supabase_realtime' and not puballtables) then alter publication supabase_realtime add table public.activities;end if;end;$$;
commit;

-- 20261229000700_family_alarms.sql
begin;
create table public.family_alarms(
 id uuid primary key default gen_random_uuid(), family_id uuid not null references public.families,sender_id uuid not null default auth.uid() references auth.users,
 target_user_id uuid references auth.users,target_scope text not null check(target_scope in ('usuario','familia_principal','todos')),
 title text not null check(length(trim(title)) between 1 and 100), message text not null check(length(message)<=600),
 urgency text not null check(urgency in ('suave','importante','urgente')),
 sound_key text generated always as (case urgency when 'urgente' then 'alarm_urgent' when 'importante' then 'alarm_important' else 'alarm_soft' end) stored,
 status text not null default 'activa' check(status in ('activa','vista','atendida','cancelada')),quick_reply text,scheduled_for timestamptz not null default now(),acknowledged_at timestamptz,created_at timestamptz not null default now(),
 check((target_scope='usuario')=(target_user_id is not null)));
create table public.alarm_recipients(alarm_id uuid references public.family_alarms, user_id uuid references auth.users,acknowledged_at timestamptz, quick_reply text, primary key(alarm_id,user_id));
alter table public.family_alarms enable row level security;alter table public.alarm_recipients enable row level security;
revoke all on public.family_alarms,public.alarm_recipients from public,anon,authenticated;
grant select on public.family_alarms,public.alarm_recipients to authenticated;
grant insert(family_id,target_scope,target_user_id,title,message,urgency,scheduled_for) on public.family_alarms to authenticated;
create policy own_delivery on public.alarm_recipients for select using(user_id=auth.uid());
create policy alarm_read on public.family_alarms for select using(public.current_household_role(family_id) is not null and
(sender_id=auth.uid() or public.current_household_role(family_id)='admin' or (exists(select from public.alarm_recipients r where r.alarm_id=id and r.user_id=auth.uid()) and (target_scope<>'familia_principal' or public.current_household_role(family_id) in ('admin','familiar_principal')))));
create policy alarm_send on public.family_alarms for insert with check(public.current_household_role(family_id) is not null and sender_id=auth.uid());
create function raices_private.deliver_alarm() returns trigger language plpgsql security definer set search_path='' as $$begin
 insert into public.alarm_recipients(alarm_id,user_id) select new.id,user_id from public.family_memberships
 where family_id=new.family_id and revoked_at is null and user_id<>new.sender_id and (new.target_scope='todos' or new.target_user_id=user_id or (new.target_scope='familia_principal' and role in ('admin','familiar_principal')));
 if not found then raise exception 'No hay destinatarios activos';end if;
 insert into public.notifications(family_id,recipient_id,sender_id,kind) select new.family_id,user_id,new.sender_id,'alarma' from public.alarm_recipients where alarm_id=new.id;
 return new;end;$$;
create trigger alarm_delivery after insert on public.family_alarms for each row execute function raices_private.deliver_alarm();
create function public.answer_alarm(p_id uuid,p_reply text) returns void language plpgsql security definer set search_path='' as $$
declare a public.family_alarms%rowtype;begin
 select * into strict a from public.family_alarms where id=p_id for update;
 if public.current_household_role(a.family_id) is null or a.status in ('cancelada','atendida') then raise exception 'Alarma inactiva';end if;
 if p_reply='cancelar' and a.sender_id=auth.uid() then update public.family_alarms set status='cancelada' where id=p_id;return;end if;
 if a.scheduled_for>now() or (a.target_scope='familia_principal' and public.current_household_role(a.family_id)='familiar_secundario') or p_reply not in ('Entendido','Voy en camino','Responder en el chat') then raise exception 'Respuesta no válida';end if;
 update public.alarm_recipients set acknowledged_at=now(),quick_reply=p_reply where alarm_id=p_id and user_id=auth.uid() and acknowledged_at is null;
 if not found then raise exception 'No hay entrega pendiente';end if;
 update public.family_alarms set status=case when exists(select from public.alarm_recipients where alarm_id=p_id and acknowledged_at is null) then 'vista' else 'atendida' end,quick_reply=p_reply,acknowledged_at=now() where id=p_id;
 end;$$;
create function public.alarm_contacts(p_family uuid) returns table(user_id uuid,display_name text) language sql stable security definer set search_path='' as $$
select m.user_id,coalesce(p.display_name,'Integrante '||left(m.user_id::text,4)) from public.family_memberships m join public.profiles p using(user_id)
where m.family_id=p_family and m.revoked_at is null and m.user_id<>auth.uid() and public.current_household_role(p_family) is not null order by 2;$$;
revoke all on function raices_private.deliver_alarm(),public.answer_alarm(uuid,text),public.alarm_contacts(uuid) from public,anon,authenticated;
grant execute on function public.answer_alarm(uuid,text),public.alarm_contacts(uuid) to authenticated;
create index alarms_by_family on public.family_alarms(family_id,scheduled_for);
do $$begin if exists(select from pg_publication where pubname='supabase_realtime' and not puballtables) then alter publication supabase_realtime add table public.family_alarms;end if;end;$$;
commit;

-- 20261229000800_archive_cleanup.sql
begin;
alter table public.monthly_archives add column revision bigint not null default 0;
create table raices_private.period_revisions(family_id uuid not null, period date not null, revision bigint not null,primary key(family_id,period));
create function raices_private.revise_period() returns trigger language plpgsql security definer set search_path='' as $$begin
 insert into raices_private.period_revisions values(new.family_id,date_trunc('month',new.day)::date,1)
 on conflict(family_id,period) do update set revision=raices_private.period_revisions.revision+1;return new;
end;$$;
create trigger revise_movement after insert or update on public.household_movements for each row execute function raices_private.revise_period();
create trigger revise_event after insert on public.event_contributions for each row execute function raices_private.revise_period();
create function public.report_revision(p_family uuid,p_month date) returns bigint language sql stable security definer set search_path='' as $$
 select case when public.current_household_role(p_family)='admin' then coalesce((select revision from raices_private.period_revisions where family_id=p_family and period=p_month),0) end;$$;
revoke insert(family_id,period,format,images) on public.monthly_archives from authenticated;
create function public.confirm_archive(p_family uuid,p_month date,p_revision bigint,p_format text,p_images int) returns void language plpgsql security definer set search_path='' as $$begin
 if public.current_household_role(p_family) is distinct from 'admin' or public.report_revision(p_family,p_month) is distinct from p_revision then raise exception 'El mes cambió. Vuelve a exportar.';end if;
 insert into public.monthly_archives(family_id,period,format,images,revision) values(p_family,p_month,p_format,p_images,p_revision);end;$$;
revoke all on function public.report_revision(uuid,date),public.confirm_archive(uuid,date,bigint,text,int),raices_private.revise_period() from public,anon,authenticated;
grant execute on function public.report_revision(uuid,date),public.confirm_archive(uuid,date,bigint,text,int) to authenticated;
create function public.month_backed_up(p_family uuid,p_month date) returns boolean language sql stable security definer set search_path='' as $$
select public.current_household_role(p_family) in ('admin','familiar_principal') and exists(
 select from public.monthly_archives a where a.family_id=p_family and a.period=p_month and a.format='PDF'
 and a.images=(select count(*) from public.receipts r where r.family_id=p_family and r.id in (
 select id from public.household_movements where family_id=p_family and day>=p_month and day<p_month+interval '1 month' union all
 select id from public.event_contributions where family_id=p_family and day>=p_month and day<p_month+interval '1 month'))
 and a.revision=coalesce((select revision from raices_private.period_revisions where family_id=p_family and period=p_month),0));$$;
revoke all on function public.month_backed_up(uuid,date) from public,anon;
grant execute on function public.month_backed_up(uuid,date) to authenticated;
create function public.cleanup_candidates(p_dry boolean default true) returns table(id uuid,path text) language plpgsql security definer set search_path='' as $$begin
 if p_dry then return query select r.id,r.path from public.receipts r where r.path is not null and not r.hold_evidence and r.evidence_expires_at<=now() order by r.evidence_expires_at limit 100;
 else return query with candidates as (select r.id from public.receipts r where r.path is not null and not r.hold_evidence and r.evidence_expires_at<=now() and (r.claim_at is null or r.claim_at<now()-interval '15 minutes') order by r.evidence_expires_at limit 100 for update skip locked) update public.receipts r set claim_at=now() from candidates c where r.id=c.id returning r.id,r.path;
 end if;end;$$;
create function public.finish_cleanup(p_id uuid,p_path text) returns void language sql security definer set search_path='' as $$
 update public.receipts r set path=null,purged_at=now(),claim_at=null where r.id=p_id and r.path=p_path and r.claim_at is not null and not r.hold_evidence and not exists(select from storage.objects o where o.name=p_path and o.bucket_id='raices-evidence');$$;
revoke all on function public.cleanup_candidates(boolean),public.finish_cleanup(uuid,text) from public,anon,authenticated;
grant execute on function public.cleanup_candidates(boolean),public.finish_cleanup(uuid,text) to service_role;
commit;

-- 20261230000100_family_access.sql
begin;
drop trigger enforce_admin on public.family_memberships;
drop trigger raices_owner_auth on auth.users;
create or replace function raices_private.create_profile() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.profiles(user_id,display_name) values(new.id,nullif(left(btrim(to_jsonb(new)->'raw_user_meta_data'->>'display_name'),80),''))
 on conflict (user_id) do nothing;
 return new;
end;$$;
create function public.create_family_with_admin(p_name text) returns uuid
language plpgsql security definer set search_path='' as $$
declare home uuid;
begin
  if auth.uid() is null then raise insufficient_privilege;end if;
  insert into public.families(name) values(btrim(p_name)) returning id into home;
  insert into public.family_memberships(family_id,user_id,role) values(home,auth.uid(),'admin');
  insert into public.membership_audit(family_id,user_id,actor_id,new_role) values(home,auth.uid(),auth.uid(),'admin');
  insert into raices_private.group_codes(family_id) values(home);
  return home;
end;
$$;


revoke all on function public.create_family_with_admin(text) from public,anon;
grant execute on function public.create_family_with_admin(text) to authenticated;
create or replace function public.new_family(p_name text) returns uuid language sql security invoker set search_path='' as $$
 select public.create_family_with_admin(p_name)
$$;
create or replace function public.redeem_household_invitation(p_token text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  recipient text;
  inv raices_private.family_invitations%rowtype;
begin
  select lower(email) into recipient from auth.users
    where id=caller for update;
  if recipient is null then
    raise exception using errcode='42501',message='Inicia sesión con correo.';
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
  if exists (select 1 from public.family_memberships where user_id=caller and role<>'admin' and revoked_at is null)
    or exists (select 1 from public.membership_requests where user_id=caller and status='pendiente') then
    raise exception using errcode='23505',message='Ya tienes un hogar o una solicitud pendiente.';
  end if;
  insert into public.membership_requests(invitation_id,family_id,user_id,email,role)
    values(inv.id,inv.family_id,caller,recipient,inv.role);
  update raices_private.family_invitations set redeemed_by=caller,redeemed_at=clock_timestamp() where id=inv.id;
  return inv.family_id;
end;
$$;


create or replace function public.decide_membership_request(p_request_id uuid,p_decision text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  req public.membership_requests%rowtype;
  actor uuid := auth.uid();
  current_email text;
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
  select lower(email) into current_email from auth.users
    where id=req.user_id for update;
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
    if exists(select from public.family_memberships where family_id=req.family_id and user_id=req.user_id and revoked_at is null) then raise exception 'Ya pertenece a este hogar';end if;
    if current_email is distinct from req.email then
      raise exception using errcode='22023',message='El correo cambió. Rechaza la solicitud y emite otra invitación.';
    end if;
    if exists (select 1 from public.family_memberships where user_id=req.user_id and role<>'admin' and revoked_at is null) then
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
  select lower(email) into recipient from auth.users where id=auth.uid() for update;
  if recipient is null then raise exception using errcode='42501',message='Inicia sesión con correo.'; end if;
  select f.id into home from public.families f join raices_private.group_codes g on g.family_id=f.id
    where g.code=token for update of f;
  if home is null or not exists(select 1 from raices_private.group_codes where code=token and family_id=home) then
    raise exception using errcode='22023',message='Código familiar incorrecto o reemplazado.';
  end if;
  if exists(select 1 from public.membership_requests where user_id=auth.uid() and family_id=home and status='pendiente') then
    return home;
  end if;
  if exists(select 1 from public.family_memberships where user_id=auth.uid() and role<>'admin' and revoked_at is null)
    or exists(select 1 from public.membership_requests where user_id=auth.uid() and status='pendiente') then
    raise exception using errcode='23505',message='Ya tienes un hogar o una solicitud pendiente.';
  end if;
  select user_id into issuer from public.family_memberships where family_id=home and role='admin' and revoked_at is null order by joined_at limit 1;
  if public.current_household_role(home) is not null then raise exception 'Ya perteneces a esta familia';end if;
  insert into raices_private.family_invitations(family_id,recipient_email,token_digest,role,issued_by,expires_at,redeemed_by,redeemed_at)
    values(home,recipient,sha256(convert_to(gen_random_uuid()::text,'UTF8')),'familiar_principal',issuer,now(),auth.uid(),now())
    returning id into ticket;
  insert into public.membership_requests(invitation_id,family_id,user_id,email,role)
    values(ticket,home,auth.uid(),recipient,'familiar_principal');
  return home;
end;
$$;


create or replace function raices_private.deliver_alarm() returns trigger language plpgsql security definer set search_path='' as $$begin
 insert into public.alarm_recipients(alarm_id,user_id) select new.id,user_id from public.family_memberships
 where family_id=new.family_id and revoked_at is null and user_id<>new.sender_id and (new.target_scope='todos' or new.target_user_id=user_id or (new.target_scope='familia_principal' and role in ('admin','familiar_principal')));
 if not found then raise exception 'Necesitas otro integrante activo que pueda recibir esta alarma.';end if;
 insert into public.notifications(family_id,recipient_id,sender_id,kind) select new.family_id,user_id,new.sender_id,'alarma' from public.alarm_recipients where alarm_id=new.id;
 return new;end;$$;

alter table public.monthly_archives add column report_day date;
create or replace function public.month_backed_up(p_family uuid,p_month date) returns boolean language sql stable security definer set search_path='' as $$
select public.current_household_role(p_family) in ('admin','familiar_principal') and exists(
 select from public.monthly_archives a where a.family_id=p_family and a.period=p_month and a.format='PDF' and a.report_day is null
 and a.images=(select count(*) from public.receipts r where r.path is not null and r.family_id=p_family and r.id in (
 select id from public.household_movements where family_id=p_family and day>=p_month and day<p_month+interval '1 month' union all
 select id from public.event_contributions where family_id=p_family and day>=p_month and day<p_month+interval '1 month'))
 and a.revision=coalesce((select revision from raices_private.period_revisions where family_id=p_family and period=p_month),0));$$;

create function public.confirm_day_archive(p_family uuid,p_day date,p_revision bigint,p_format text,p_images int) returns void
language plpgsql security definer set search_path='' as $$
declare m date:=date_trunc('month',p_day)::date;
begin
 if public.current_household_role(p_family) is distinct from 'admin' or public.report_revision(p_family,m) is distinct from p_revision then raise exception 'El informe cambió';end if;
 insert into public.monthly_archives(family_id,period,report_day,format,images,revision) values(p_family,m,p_day,p_format,p_images,p_revision);
end;$$;
revoke all on function public.confirm_day_archive(uuid,date,bigint,text,int) from public,anon;
grant execute on function public.confirm_day_archive(uuid,date,bigint,text,int) to authenticated;
alter type public.personal_transaction_kind add value if not exists 'transferencia';
commit;

-- 20261230000200_personal_finance.sql
begin;
create table public.personal_accounts (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 name text not null check(length(trim(name)) between 1 and 100), unique(user_id,name), kind text not null, opening bigint not null default 0
);
create table public.personal_categories (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 name text not null check(length(trim(name)) between 1 and 100), unique(user_id,name),icon text not null default 'Casa',color text not null default 'Bosque',archived boolean not null default false
);
create table public.personal_budgets (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 period date not null,category_id uuid not null,amount bigint not null check(amount>0), unique(user_id,period,category_id),
 foreign key(user_id,category_id) references public.personal_categories(user_id,id)
);
create table public.personal_recurring_payments (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 name text not null check(length(trim(name)) between 1 and 100),amount bigint not null check(amount>0),account_id uuid not null,
 foreign key(user_id,account_id) references public.personal_accounts(user_id,id),frequency text not null check(frequency in ('Semanal','Quincenal','Mensual','Anual')),due date not null,notice_days integer not null check(notice_days between 0 and 365)
);
create table public.personal_goals (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 name text not null check(length(trim(name)) between 1 and 100),amount bigint not null check(amount>0),saved bigint not null default 0 check(saved>=0),due date not null
);
create table public.personal_debts (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 name text not null check(length(trim(name)) between 1 and 100),amount bigint not null check(amount>=0),installment bigint not null check(installment>0),rate numeric(10,4) not null check(rate>=0),rate_kind text not null,terms int not null check(terms>0),cutoff date not null,due date not null
);
create table public.personal_ious (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 name text not null check(length(trim(name)) between 1 and 100),concept text not null,kind text not null check(kind in ('Cobrar','Pagar')),original bigint not null check(original>0),amount bigint not null check(amount between 0 and original),due date not null,status text generated always as (case when amount=0 then 'saldada' when amount=original then 'pendiente' else 'parcial' end) stored
);
create table public.personal_preferences (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 unique(user_id), reserve_percent integer not null check(reserve_percent between 0 and 100)
);
create table public.split_expenses (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 name text not null check(length(trim(name)) between 1 and 100),payer text not null,amount bigint not null check(amount>0),mode text not null,created_at timestamptz not null default now()
);
create table public.split_shares (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references auth.users on delete cascade, unique(user_id,id),
 expense_id uuid not null,
 foreign key(user_id,expense_id) references public.split_expenses(user_id,id) on delete cascade,person text not null,amount bigint not null check(amount>=0),paid boolean not null default false,unique(expense_id,person)
);
do $$declare t text;begin
 foreach t in array array['personal_accounts','personal_categories','personal_budgets','personal_recurring_payments','personal_goals','personal_debts','personal_ious','personal_preferences','split_expenses','split_shares'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select,insert,update on public.%I to authenticated',t);
  execute format('create policy owner_only on public.%I for all to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()))',t);
 end loop;
end;$$;

alter table public.personal_transactions
 add column account_id uuid,add column destination_account_id uuid,add column category_id uuid,
 add column notes text,add column receipt_path text,add column transfer_reference text,
 add foreign key(user_id,account_id) references public.personal_accounts(user_id,id),
 add foreign key(user_id,destination_account_id) references public.personal_accounts(user_id,id),
 add foreign key(user_id,category_id) references public.personal_categories(user_id,id),
 add constraint transfer_pair check ((kind='transferencia' and account_id is not null and destination_account_id is not null and account_id<>destination_account_id)
 or (kind<>'transferencia' and destination_account_id is null)),
 add constraint private_path check(receipt_path is null or split_part(receipt_path,'/',1)=user_id::text);
grant insert(account_id,destination_account_id,category_id,notes,receipt_path,transfer_reference) on public.personal_transactions to authenticated;
insert into public.personal_accounts(user_id,name,kind) select user_id,'Efectivo','Efectivo' from public.profiles;
update public.personal_transactions t set account_id=a.id from public.personal_accounts a where a.user_id=t.user_id;
create function raices_private.open_wallet() returns trigger language plpgsql security definer set search_path='' as $$
begin insert into public.personal_accounts(user_id,name,kind) values(new.user_id,'Efectivo','Efectivo');return new;end;$$;
create trigger wallet_on_signup after insert on public.profiles for each row execute function raices_private.open_wallet();
create function raices_private.default_cash() returns trigger language plpgsql security definer set search_path='' as $$
begin if new.account_id is null then select id into new.account_id from public.personal_accounts where user_id=new.user_id and kind='Efectivo' order by name limit 1;end if;return new;end;$$;
create trigger default_cash before insert on public.personal_transactions for each row execute function raices_private.default_cash();
revoke all on function raices_private.open_wallet(),raices_private.default_cash() from public,anon,authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('raices-personal','raices-personal',false,358400,array['image/jpeg']);
create policy private_upload on storage.objects for insert to authenticated with check(bucket_id='raices-personal' and split_part(name,'/',1)=auth.uid()::text);
create policy private_download on storage.objects for select to authenticated using(bucket_id='raices-personal' and split_part(name,'/',1)=auth.uid()::text);

-- La operación y su contrapartida se confirman juntas y una sola vez.
create function public.wallet_payment(p_id uuid,p_source text,p_expected text,p_operation uuid,p_account uuid,p_amount bigint,p_path text default null)
returns void language plpgsql security invoker set search_path='' as $$
declare title text; direction public.personal_transaction_kind:='gasto';begin
 if exists(select from public.personal_transactions where user_id=auth.uid() and operation_id=p_operation) then return;end if;
 case p_source
 when 'recurrente' then
 update public.personal_recurring_payments set due=(due+case frequency when 'Semanal' then interval '7 days' when 'Quincenal' then interval '15 days' when 'Anual' then interval '1 year' else interval '1 month' end)::date
 where id=p_id and due=p_expected::date and amount=p_amount returning name into title;
 when 'deuda' then update public.personal_debts set amount=amount-p_amount where id=p_id and amount=p_expected::bigint returning name into title;
 when 'cuenta' then update public.personal_ious set amount=amount-p_amount where id=p_id and amount=p_expected::bigint returning name,case when kind='Cobrar' then 'ingreso' else 'gasto' end into title,direction;
 else raise exception 'Tipo de pago desconocido';end case;
 if title is null then raise exception 'Los datos cambiaron. Actualiza la vista.';end if;
 insert into public.personal_transactions(operation_id,kind,concept,amount_cop,account_id,receipt_path)
 values(p_operation,direction,title,p_amount,p_account,p_path);
end;$$;

create function public.save_split(p_id uuid,p_name text,p_amount bigint,p_mode text,p_payer text,p_shares jsonb) returns void language plpgsql security invoker set search_path='' as $$
begin
 if exists(select from public.split_expenses where id=p_id) then return;end if;
 insert into public.split_expenses(id,name,amount,mode,payer) values(p_id,p_name,p_amount,p_mode,p_payer);
 insert into public.split_shares(expense_id,person,amount,paid)
 select p_id,key,value::bigint,key=p_payer from jsonb_each_text(p_shares);
 if (select sum(amount) from public.split_shares where expense_id=p_id) is distinct from p_amount::numeric then raise exception 'Revisa el reparto';end if;
end;$$;

alter table public.household_movements add column registered_at timestamptz;
alter table public.household_movements alter column registered_at set default now();
create function public.my_streak() returns integer language sql stable security definer set search_path='' as $$
 with days as (
 select (created_at at time zone 'America/Bogota')::date d from public.personal_transactions where user_id=auth.uid()
 union select coalesce((registered_at at time zone 'America/Bogota')::date,day) from public.household_movements where author=auth.uid() and not voided
 union select day from public.event_contributions where author=auth.uid()
 ), ranked as (select d,row_number() over(order by d desc)::int n,max(d) over() last_day from days)
 select count(*)::int from ranked where last_day>=(now() at time zone 'America/Bogota')::date-1 and d=last_day-(n-1)
$$;
revoke all on function public.wallet_payment(uuid,text,text,uuid,uuid,bigint,text), public.save_split(uuid,text,bigint,text,text,jsonb),public.my_streak() from public,anon;
grant execute on function public.wallet_payment(uuid,text,text,uuid,uuid,bigint,text), public.save_split(uuid,text,bigint,text,text,jsonb),public.my_streak() to authenticated;

create table public.family_contribution_rules(
 family_id uuid not null references public.families, member_id uuid not null, mode text not null check(mode in ('Iguales','Porcentaje','Fijo')), amount bigint not null check(amount>=0 and (mode<>'Porcentaje' or amount<=100)),primary key(family_id,member_id),
 foreign key(family_id,member_id) references public.family_memberships(family_id,user_id));
create table public.family_reimbursements(
 family_id uuid not null, movement_id uuid primary key references public.household_movements, payer uuid not null,debtor uuid,settled boolean not null default false,
 foreign key(family_id,payer) references public.family_memberships(family_id,user_id),foreign key(family_id,debtor) references public.family_memberships(family_id,user_id));
alter table public.family_contribution_rules enable row level security;
alter table public.family_reimbursements enable row level security;
revoke all on public.family_contribution_rules,public.family_reimbursements from public,anon,authenticated;
grant select,insert,update on public.family_contribution_rules,public.family_reimbursements to authenticated;
create policy read_rules on public.family_contribution_rules for select using(public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy manage_rules on public.family_contribution_rules for all using(public.current_household_role(family_id)='admin') with check(public.current_household_role(family_id)='admin' and exists(select from public.family_memberships m where m.family_id=family_contribution_rules.family_id and m.user_id=member_id and m.revoked_at is null and m.role<>'familiar_secundario'));
create policy read_reimbursements on public.family_reimbursements for select using(public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy manage_reimbursements on public.family_reimbursements for all using(public.current_household_role(family_id)='admin')
 with check(public.current_household_role(family_id)='admin' and exists(select from public.household_movements m where m.id=movement_id and m.family_id=family_reimbursements.family_id and m.kind='gasto' and not m.voided));
alter table public.activities add column responsible uuid,add foreign key(family_id,responsible) references public.family_memberships(family_id,user_id);
grant insert(responsible) on public.activities to authenticated;
commit;

-- 20261230000300_shared_goals.sql
begin;

alter table public.activities add column description text not null default '' check(length(description)<=2000);
grant insert(description) on public.activities to authenticated;
alter table public.notifications add column message text;
alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add check(kind in ('mensaje','solicitud','aprobada','rechazada','alarma','evento','proposito'));
create policy contribution_notice on public.notifications for select to authenticated
 using(recipient_id=auth.uid() and message is not null and (
   (kind='evento' and public.current_household_role(family_id) is not null)
   or (kind='proposito' and public.current_household_role(family_id) in ('admin','familiar_principal'))));
alter table public.event_contributions add column has_receipt boolean not null default true;
create policy event_creator_read on public.event_contributions for select to authenticated
 using (exists(select from public.activities a where a.id=activity_id and a.creator=auth.uid()));

create table public.event_reactions (
 event_id uuid not null references public.activities on delete cascade,
 user_id uuid not null default auth.uid() references auth.users on delete cascade,
 reaction text not null check(reaction in ('like','love','support','strong','sad')),
 primary key(event_id,user_id)
);
alter table public.event_reactions enable row level security;
revoke all on public.event_reactions from public,anon,authenticated;
grant select,insert,delete,update(reaction,event_id,user_id) on public.event_reactions to authenticated;
create policy read_reactions on public.event_reactions for select to authenticated using(
 exists(select from public.activities a where a.id=event_id and a.kind='evento'));
create policy own_reactions on public.event_reactions for all to authenticated using(
 user_id=auth.uid() and exists(select from public.activities a where a.id=event_id and a.kind='evento'))
 with check(user_id=auth.uid() and exists(select from public.activities a where a.id=event_id and a.kind='evento'));

create table public.household_purposes (
 id uuid primary key default gen_random_uuid(),
 family_id uuid not null references public.families,
 creator_id uuid not null default auth.uid() references auth.users,
 title text not null check(length(btrim(title)) between 1 and 140),
 description text not null default '' check(length(description)<=2000),
 image_path text, budget_cop bigint not null check(budget_cop between 1 and 9007199254740991),
 collected_cop bigint not null default 0 check(collected_cop>=0),
 target_date date not null, status text not null default 'activo' check(status in ('activo','cumplido')),
 unique(family_id,id),
 check(image_path is null or image_path like family_id::text||'/'||creator_id::text||'/%')
);
create table public.purpose_contributions (
 id uuid primary key, family_id uuid not null, purpose_id uuid not null,
 author uuid not null references auth.users, amount bigint not null check(amount between 1 and 9007199254740991),
 day date not null,foreign key(family_id,purpose_id) references public.household_purposes(family_id,id)
);
create index purpose_month on public.purpose_contributions(family_id,day);
alter table public.household_purposes enable row level security;
alter table public.purpose_contributions enable row level security;
revoke all on public.household_purposes,public.purpose_contributions from public,anon,authenticated;
grant select on public.household_purposes,public.purpose_contributions to authenticated;
grant insert(family_id,title,description,image_path,budget_cop,target_date) on public.household_purposes to authenticated;
create policy internal_read on public.household_purposes for select to authenticated
 using(public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy internal_create on public.household_purposes for insert to authenticated
 with check(creator_id=auth.uid() and public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy internal_read on public.purpose_contributions for select to authenticated
 using(public.current_household_role(family_id) in ('admin','familiar_principal'));

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('raices-purposes','raices-purposes',false,358400,array['image/jpeg']);
create policy purpose_image on storage.objects for select to authenticated using(
 bucket_id='raices-purposes' and exists(select from public.household_purposes h where h.image_path=storage.objects.name));
create policy purpose_upload on storage.objects for insert to authenticated with check(
 bucket_id='raices-purposes' and split_part(name,'/',2)=auth.uid()::text and
 exists(select from public.family_memberships m where m.user_id=auth.uid() and m.family_id::text=split_part(name,'/',1)
 and m.revoked_at is null and m.role in ('admin','familiar_principal')));

do $$begin
 if exists(select from pg_publication where pubname='supabase_realtime' and not puballtables) then
  alter publication supabase_realtime add table public.event_reactions, public.household_purposes;
 end if;
end;$$;

-- La contrapartida de una colaboración se conserva incluso después de dejar el grupo.
alter table public.personal_transactions add column linked_kind text check(linked_kind in ('hogar','evento','proposito'));
update public.personal_transactions t set linked_kind='hogar'
 from public.household_movements m where m.pocket and m.id=t.operation_id and m.author=t.user_id;
create policy manual_update on public.personal_transactions as restrictive for update to authenticated
 using(linked_kind is null) with check(linked_kind is null);
create policy manual_delete on public.personal_transactions as restrictive for delete to authenticated using(linked_kind is null);
grant update(category_id,notes,transfer_reference,account_id) on public.personal_transactions to authenticated;
grant delete on public.personal_accounts, public.personal_categories, public.personal_budgets,
 public.personal_recurring_payments, public.personal_goals, public.personal_debts, public.personal_ious,
 public.personal_preferences,public.split_expenses,public.split_shares to authenticated;
-- Borrar un concepto conserva los movimientos y sus importes.
create function public.remove_concept(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform 1 from public.personal_categories where user_id=auth.uid() and id=p_id for update;
 if not found then raise exception 'Concepto no disponible'; end if;
 update public.personal_transactions set category_id=null where user_id=auth.uid() and category_id=p_id;
 delete from public.personal_budgets where user_id=auth.uid() and category_id=p_id;
 delete from public.personal_categories where user_id=auth.uid() and id=p_id;
end;$$;

create function public.save_concept(p_id uuid,p_name text,p_icon text,p_color text,p_period date,p_limit bigint)
returns void language plpgsql security invoker set search_path='' as $$
begin
 if p_id is null then
  insert into public.personal_categories(name,icon,color) values(btrim(p_name),p_icon,p_color) returning id into p_id;
 else
  update public.personal_categories set name=btrim(p_name),icon=p_icon,color=p_color where id=p_id and user_id=auth.uid();
  if not found then raise exception 'Concepto no disponible';end if;
 end if;
 insert into public.personal_budgets(category_id,period,amount) values(p_id,date_trunc('month',p_period)::date,p_limit)
 on conflict(user_id,period,category_id) do update set amount=excluded.amount;
end;$$;

-- Cierra la vía anterior de aportes sin cargo y conserva el responsable de cada servicio.
create or replace function public.record_operation(p_id uuid,p_family uuid,p_kind text,p_amount bigint,p_category text,p_concept text,p_evidence text,p_note text,p_pocket boolean default false,p_activity uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); role_name text:=public.current_household_role(p_family); d date:=(now() at time zone 'America/Bogota')::date;
 obj text:=p_family::text||'/'||uid::text||'/'||p_id::text||'.jpg'; n int; activity public.activities%rowtype;
begin
 if role_name is null or role_name='familiar_secundario' or p_kind='evento' then raise exception 'Acceso denegado';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 if exists(select from public.receipts where id=p_id and author=uid and family_id=p_family) then return;end if;
 select (metadata->>'size')::integer into strict n from storage.objects where bucket_id='raices-evidence' and name=obj and metadata->>'mimetype'='image/jpeg';
 if p_activity is not null then
 select * into strict activity from public.activities where id=p_activity and family_id=p_family and not done for update;
 if (activity.kind='evento' and p_kind<>'evento') or (activity.kind<>'evento' and p_kind<>'gasto') then raise exception 'Operación incompatible';end if;
 end if;
 insert into public.receipts(id,family_id,author,path,bytes,evidence_type,note,evidence_expires_at) values(p_id,p_family,uid,obj,n,p_evidence,p_note,(date_trunc('month',d::timestamp)+interval '1 month 7 days') at time zone 'America/Bogota');
 insert into public.household_movements(id,family_id,author,kind,amount,category,concept,day,pocket,activity_id) values(p_id,p_family,uid,p_kind,p_amount,p_category,p_concept,d,p_pocket,p_activity);
 if p_pocket then
 if p_kind<>'aporte' then raise exception 'Debe ser aporte';end if;
 insert into public.personal_transactions(user_id,operation_id,kind,amount_cop,concept,linked_kind) values(uid,p_id,'gasto',p_amount,'Aporte al hogar','hogar');
 end if;
 if p_activity is not null then
 update public.activities set done=true where id=p_activity;
 if activity.recurrence<>'ninguna' then
 insert into public.activities(family_id,creator,kind,title,due,recurrence,responsible) values(p_family,uid,activity.kind,activity.title,(activity.due+case when activity.recurrence='mensual' then interval '1 month' else interval '7 days' end)::date,activity.recurrence,activity.responsible);
 end if;end if;
end;$$;


create policy keep_default_cash on public.personal_accounts as restrictive for delete to authenticated
 using(kind<>'Efectivo' or name<>'Efectivo');

-- La cuenta de origen nunca se guarda en las tablas compartidas.
create function raices_private.contribute(p_id uuid,p_item uuid,p_account uuid,p_amount bigint,p_event boolean,p_receipt boolean)
returns boolean language plpgsql security definer set search_path='' as $$
declare
 uid uuid:=auth.uid(); f uuid; owner_id uuid; label text; finished boolean; active boolean;
 source_kind text:=case when p_event then 'evento' else 'proposito' end;
 d date:=(now() at time zone 'America/Bogota')::date;
 obj text; n int; available numeric; person text; formatted text;
begin
 if uid is null or p_amount is null or p_amount not between 1 and 9007199254740991 or p_id is null then
  raise exception 'Monto o sesión no válidos';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 if p_event then
  select family_id,creator,title,not done into f,owner_id,label,active
    from public.activities where id=p_item and kind='evento' for update;
 else
  select family_id,creator_id,title,status='activo' into f,owner_id,label,active
    from public.household_purposes where id=p_item for update;
 end if;
 if f is null or not exists(select from public.family_memberships m where m.family_id=f and m.user_id=uid
     and m.revoked_at is null and (p_event or m.role in ('admin','familiar_principal')) for share)
 then raise exception using errcode='42501',message='Sin acceso a este aporte.';end if;
 if exists(select from public.personal_transactions where user_id=uid and operation_id=p_id
    and linked_kind=source_kind and account_id=p_account and amount_cop=p_amount)
   and ((p_event and exists(select from public.event_contributions where id=p_id and activity_id=p_item and author=uid))
     or (not p_event and exists(select from public.purpose_contributions where id=p_id and purpose_id=p_item and author=uid))) then
  return not active;
 end if;
 if not active then raise exception 'Esta meta ya se cumplió.';end if;
 select opening into available from public.personal_accounts where id=p_account and user_id=uid for update;
 if not found then raise exception using errcode='42501',message='Cuenta personal no disponible.';end if;
 select available+coalesce(sum(case when destination_account_id=p_account or kind='ingreso' then amount_cop else -amount_cop end),0)
 into available from public.personal_transactions where user_id=uid and (account_id=p_account or destination_account_id=p_account);
 if available<p_amount then raise exception 'Saldo insuficiente en la cuenta seleccionada.';end if;
 insert into public.personal_transactions(user_id,operation_id,kind,amount_cop,transaction_date,concept,account_id,linked_kind)
 values(uid,p_id,'gasto',p_amount,d,case when p_event then 'Evento · ' else 'Propósito · ' end||label,p_account,source_kind);
 if p_event then
  if p_receipt then
   obj:=f::text||'/'||uid::text||'/'||p_id::text||'.jpg';
   select (metadata->>'size')::integer into strict n from storage.objects where bucket_id='raices-evidence' and name=obj and metadata->>'mimetype'='image/jpeg';
   insert into public.receipts(id,family_id,author,path,bytes,evidence_type,note,evidence_expires_at)
   values(p_id,f,uid,obj,n,'evidencia_alternativa','Comprobante de aporte',(date_trunc('month',d::timestamp)+interval '1 month 7 days') at time zone 'America/Bogota');
  end if;
  insert into public.event_contributions(id,family_id,activity_id,author,amount,day,has_receipt)
    values(p_id,f,p_item,uid,p_amount,d,p_receipt);
  update public.activities set collected=collected+p_amount,done=target>0 and collected+p_amount>=target
   where id=p_item returning done into finished;
 else
  insert into public.purpose_contributions(id,family_id,purpose_id,author,amount,day) values(p_id,f,p_item,uid,p_amount,d);
  update public.household_purposes set collected_cop=collected_cop+p_amount,
   status=case when collected_cop+p_amount>=budget_cop then 'cumplido' else 'activo' end
   where id=p_item returning status='cumplido' into finished;
 end if;
 select display_name into person from public.profiles where user_id=uid;
 formatted:=replace(to_char(p_amount,'FM999,999,999,999,999,990'),',','.');
 if exists(select from public.family_memberships where family_id=f and user_id=owner_id and revoked_at is null
     and (p_event or role in ('admin','familiar_principal'))) then
  insert into public.notifications(family_id,recipient_id,sender_id,kind,message)
  values(f,owner_id,uid,source_kind,coalesce(person,'Un integrante')||' te aportó COP '||formatted||' en '||label);
 end if;
 return finished;
end;$$;
revoke all on function raices_private.contribute(uuid,uuid,uuid,bigint,boolean,boolean) from public,anon,authenticated;
create function public.contribute_to_event(p_id uuid,p_event uuid,p_account uuid,p_amount bigint,p_receipt boolean default false)
returns boolean language sql security definer set search_path='' as $$
 select raices_private.contribute(p_id,p_event,p_account,p_amount,true,p_receipt)
$$;
create function public.contribute_to_purpose(p_id uuid,p_purpose uuid,p_account uuid,p_amount bigint)
returns boolean language sql security definer set search_path='' as $$
 select raices_private.contribute(p_id,p_purpose,p_account,p_amount,false,false)
$$;
revoke all on function public.contribute_to_event(uuid,uuid,uuid,bigint,boolean),public.contribute_to_purpose(uuid,uuid,uuid,bigint),
 public.remove_concept(uuid),public.save_concept(uuid,text,text,text,date,bigint) from public,anon;
grant execute on function public.contribute_to_event(uuid,uuid,uuid,bigint,boolean),public.contribute_to_purpose(uuid,uuid,uuid,bigint),
 public.remove_concept(uuid),public.save_concept(uuid,text,text,text,date,bigint) to authenticated;
commit;
