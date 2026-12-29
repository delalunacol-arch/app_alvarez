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
