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
