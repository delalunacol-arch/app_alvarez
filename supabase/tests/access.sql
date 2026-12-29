-- Run against a disposable database after applying the Raíces migrations.
begin;

create function pg_temp.must(condition boolean, description text)
returns void language plpgsql as $$
begin
  if condition is distinct from true then
    raise exception 'Prueba fallida: %', description;
  end if;
end;
$$;

insert into auth.users (id, email, email_confirmed_at) values
  ('10000000-0000-0000-0000-000000000001', 'admin-a@raices.test', now()),
  ('10000000-0000-0000-0000-000000000002', 'miembro@raices.test', now()),
  ('10000000-0000-0000-0000-000000000003', 'externo@raices.test', now()),
  ('10000000-0000-0000-0000-000000000004', 'admin-b@raices.test', now());

insert into public.families (id, name) values
  ('20000000-0000-0000-0000-000000000001', 'Familia A'),
  ('20000000-0000-0000-0000-000000000002', 'Familia B');

insert into public.family_memberships (family_id, user_id, role) values
  ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'admin'),
  ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000004', 'admin');

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
select pg_temp.must((select count(*) = 1 from public.families), 'el administrador ve únicamente su hogar');
select set_config('raices.test.member_token', public.issue_household_invitation(
  '20000000-0000-0000-0000-000000000001', 'miembro@raices.test', 'familiar_principal'
), true);
select set_config('raices.test.guest_token', public.issue_household_invitation(
  '20000000-0000-0000-0000-000000000001', 'externo@raices.test', 'familiar_secundario'
), true);

do $$
begin
  begin
    perform public.set_household_member_role(
      '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', null);
    raise exception 'Se perdió el último administrador';
  exception when check_violation then null;
  end;
  begin
    perform public.issue_household_invitation(
      '20000000-0000-0000-0000-000000000002', 'otro@raices.test', 'familiar_principal');
    raise exception 'El administrador pudo invitar a un hogar ajeno';
  exception when insufficient_privilege then null;
  end;
end;
$$;

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
  begin
    perform public.redeem_household_invitation(current_setting('raices.test.member_token'));
    raise exception 'Se pudo canjear el código con otro correo';
  exception when invalid_parameter_value then null;
  end;
end;
$$;
select pg_temp.must(
  public.redeem_household_invitation(current_setting('raices.test.guest_token')) =
    '20000000-0000-0000-0000-000000000001'::uuid, 'el invitado solicita su membresía');
select pg_temp.must((select count(*)=0 from public.family_memberships), 'el código antiguo no concede acceso');
select set_config('raices.test.request', (select id::text from public.membership_requests), true);
do $$
begin
  begin
    perform public.decide_membership_request(current_setting('raices.test.request')::uuid,'aprobada');
    raise exception 'Se permitió la autoaprobación';
  exception when insufficient_privilege then null; end;
  begin
    update public.membership_requests set status='aprobada';
    raise exception 'Se permitió modificar solicitudes directamente';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.family_memberships(family_id,user_id,role)
      values ('20000000-0000-0000-0000-000000000001', auth.uid(),'admin');
    raise exception 'Se permitió crear membresías directamente';
  exception when insufficient_privilege then null; end;
end;
$$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000004', true);
select pg_temp.must((select count(*)=0 from public.membership_requests), 'solicitud invisible en otro hogar');
do $$
begin
  begin
    perform public.decide_membership_request(current_setting('raices.test.request')::uuid,'aprobada');
    raise exception 'Otro hogar aceptó al invitado';
  exception when insufficient_privilege then null; end;
end;
$$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
select public.decide_membership_request(current_setting('raices.test.request')::uuid,'aprobada');
select public.decide_membership_request(current_setting('raices.test.request')::uuid,'aprobada');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
select pg_temp.must(
  (select role = 'familiar_secundario' from public.family_memberships), 'el invitado recibe el rol indicado');
select pg_temp.must(
  (select count(*) = 0 from public.membership_audit), 'el invitado no lee la auditoría');
insert into public.personal_transactions (operation_id, kind, amount_cop, concept)
values ('30000000-0000-0000-0000-000000000001', 'gasto', 10000, 'Dato del bolsillo del invitado');
select pg_temp.must(
  (select count(*) = 1 from public.personal_transactions), 'el invitado ve su bolsillo');

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000002', true);
select pg_temp.must((select count(*) = 1 from public.profiles), 'la cuenta solo ve su perfil');
select pg_temp.must((select count(*) = 0 from public.families), 'la cuenta nueva no ve hogares');
select pg_temp.must(
  public.request_household_access(current_setting('raices.test.member_token')) =
    '20000000-0000-0000-0000-000000000001'::uuid, 'el miembro canjea su invitación');
select pg_temp.must(
  public.redeem_household_invitation(current_setting('raices.test.member_token')) =
    '20000000-0000-0000-0000-000000000001'::uuid, 'un reintento del mismo usuario es idempotente');
select pg_temp.must((select count(*)=0 from public.families), 'el solicitante no ve el hogar');
select pg_temp.must((select count(*)=1 from public.membership_requests), 'solo ve su propia solicitud');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
select public.decide_membership_request(id,'rechazada') from public.membership_requests where status='pendiente';
select set_config('raices.test.new_code', public.issue_household_invitation(
 '20000000-0000-0000-0000-000000000001','miembro@raices.test','familiar_principal'), true);
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000002', true);
select pg_temp.must((select count(*)=0 from public.family_memberships),'rechazado sin acceso');
do $$
begin
  begin
    perform public.request_household_access(current_setting('raices.test.member_token'));
    raise exception 'Se reutilizó una invitación rechazada';
  exception when invalid_parameter_value then null; end;
end;
$$;
select public.request_household_access(current_setting('raices.test.new_code'));
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
select public.decide_membership_request(id,'aprobada') from public.membership_requests where status='pendiente';
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000002', true);
select pg_temp.must((select role = 'familiar_principal' from public.family_memberships), 'el miembro tiene su rol');

do $$
begin
  begin
    update public.family_memberships set role = 'admin' where user_id = auth.uid();
    raise exception 'El miembro se pudo promover directamente';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.set_household_member_role(
      '20000000-0000-0000-0000-000000000001', auth.uid(), 'admin');
    raise exception 'El miembro se pudo promover mediante RPC';
  exception when insufficient_privilege then null;
  end;
end;
$$;

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
select pg_temp.must((select count(*) = 0 from public.personal_transactions), 'el admin no lee el bolsillo ajeno');
select pg_temp.must((select count(*) = 2 from public.membership_audit), 'auditoría de ambos ingresos al hogar');
select set_config('raices.test.second_guest_token', public.issue_household_invitation(
  '20000000-0000-0000-0000-000000000001', 'externo@raices.test', 'familiar_principal'
), true);
select public.set_household_member_role(
  '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000003', null);

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
select pg_temp.must((select count(*) = 0 from public.families), 'la revocación corta el acceso al hogar');
select pg_temp.must((select count(*) = 1 from public.personal_transactions), 'la revocación conserva el bolsillo');
do $$
begin
  begin
    perform public.redeem_household_invitation(current_setting('raices.test.guest_token'));
    raise exception 'La invitación ya canjeada reactivó una membresía revocada';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.redeem_household_invitation(current_setting('raices.test.second_guest_token'));
    raise exception 'Una invitación pendiente reactivó una membresía revocada';
  exception when invalid_parameter_value then null;
  end;
end;
$$;

set local role anon;
do $$
begin
  begin
    perform public.request_household_access(current_setting('raices.test.member_token'));
    raise exception 'Una sesión anónima solicitó acceso';
  exception when insufficient_privilege then null; end;
  begin
    perform public.current_household_role('20000000-0000-0000-0000-000000000001');
    raise exception 'Una sesión anónima accedió a la función de membresía';
  exception when insufficient_privilege then null;
  end;
end;
$$;

rollback;
