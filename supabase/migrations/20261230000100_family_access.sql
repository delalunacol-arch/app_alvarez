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
