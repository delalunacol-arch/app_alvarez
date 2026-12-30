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
