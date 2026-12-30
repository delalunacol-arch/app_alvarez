begin;
insert into raices_private.owner_config(email,household_name) values ('owner@raices.test','Familia ficticia');
insert into auth.users(id,email,email_confirmed_at) values
('10000000-0000-0000-0000-000000000011','owner@raices.test',null),
('10000000-0000-0000-0000-000000000012','member@raices.test',now());
do $$begin
  if exists(select 1 from public.family_memberships) then raise exception 'Acceso sin verificar'; end if;
end;$$;
update auth.users set email_confirmed_at=now() where email='owner@raices.test';
select raices_private.activate_owner();
select set_config('raices.home',(select id::text from public.families),true);
insert into public.family_memberships(family_id,user_id,role)
values(current_setting('raices.home')::uuid,'10000000-0000-0000-0000-000000000012','familiar_principal');
do $$begin
  if (select count(*) from public.family_memberships where role='admin' and user_id='10000000-0000-0000-0000-000000000011')<>1 then
    raise exception 'No se activó al titular'; end if;
  begin
    update auth.users set email='otro@raices.test' where email='owner@raices.test';
    raise exception 'Se permitió cambiar el correo';
  exception when insufficient_privilege then null;end;
end;$$;
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000011',true);
do $$begin
  begin
    perform public.set_household_member_role(current_setting('raices.home')::uuid,
      '10000000-0000-0000-0000-000000000012','admin');
    raise exception 'Se permitió un segundo administrador';
  exception when insufficient_privilege then null;end;
end;$$;
select set_config('raices.second',public.new_family('Otro hogar')::text,true);
select set_config('raices.code',public.family_code(current_setting('raices.second')::uuid),true);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000012',true);
do $$begin
  begin
    perform public.new_family('Ajena');
    raise exception 'Un miembro creó una familia';
  exception when insufficient_privilege then null; end;
  begin
    perform public.family_code(current_setting('raices.home')::uuid);
    raise exception 'Un miembro obtuvo el código';
  exception when insufficient_privilege then null; end;
end;$$;
update public.profiles set avatar='11234',display_name='Nina' where user_id=auth.uid();
insert into public.chat_messages(family_id,body) values(current_setting('raices.home')::uuid,'Hola');
reset role;
insert into auth.users(id,email,email_confirmed_at) values('10000000-0000-0000-0000-000000000013','other@raices.test',now());
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000013',true);
select public.request_household_access(current_setting('raices.code'));
do $$begin
  if exists(select 1 from public.families) or exists(select 1 from public.chat_messages)
    or exists(select 1 from public.notifications) or exists(select 1 from public.visible_avatars(array['10000000-0000-0000-0000-000000000012'::uuid]))
  then raise exception 'Fuga hacia cuenta pendiente'; end if;
  begin
    insert into public.chat_messages(family_id,body) values(current_setting('raices.second')::uuid,'Sin aprobar');
    raise exception 'Mensaje sin aprobar';
  exception when insufficient_privilege then null; end;
end;$$;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000011',true);
do $$begin
 if (select count(*) from public.notifications)<>2 or not exists(
   select 1 from public.visible_avatars(array['10000000-0000-0000-0000-000000000012'::uuid]) where avatar='11234')
 then raise exception 'Falta aviso o avatar'; end if;
end;$$;
select public.decide_membership_request(id,'aprobada') from public.membership_requests where status='pendiente';
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000013',true);
do $$begin
 if exists(select 1 from public.chat_messages) or not exists(select 1 from public.notifications where kind='aprobada')
 then raise exception 'Cruce de grupos o aviso ausente'; end if;
end;$$;
-- Una cuenta del otro hogar no ve alarmas privadas, aunque conozca el identificador.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000012',true);
insert into public.family_alarms(family_id,target_scope,title,message,urgency)
values(current_setting('raices.home')::uuid,'todos','Prueba','Ayuda ficticia','urgente');
select set_config('raices.alarm',(select id::text from public.family_alarms),true);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000013',true);
do $$begin
 if exists(select from public.family_alarms) then raise exception 'Alarma ajena visible';end if;
end;$$;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000011',true);
select public.answer_alarm(current_setting('raices.alarm')::uuid,'Voy en camino');
do $$begin
 if not exists(select from public.family_alarms where status='atendida') then raise exception 'Falta confirmación';end if;
end;$$;
reset role;
insert into storage.objects(bucket_id,name,metadata)
select 'raices-evidence',current_setting('raices.home')||'/10000000-0000-0000-0000-000000000012/20000000-0000-0000-0000-000000000001.jpg','{"size":1024,"mimetype":"image/jpeg"}';
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000012',true);
select public.record_operation('20000000-0000-0000-0000-000000000001',current_setting('raices.home')::uuid,'aporte',40000,'Otros','Ficticio','factura_oficial','',true);
select public.record_operation('20000000-0000-0000-0000-000000000001',current_setting('raices.home')::uuid,'aporte',40000,'Otros','Ficticio','factura_oficial','',true);
do $$begin
 if (select sum(amount) from public.household_movements)<>40000 or (select sum(amount_cop) from public.personal_transactions)<>40000 then raise exception 'Duplicado';end if;
end;$$;
reset role;
update public.receipts set evidence_expires_at=now()-interval '1 day',hold_evidence=true;
do $$begin
 if exists(select from public.cleanup_candidates(false)) then raise exception 'Retención ignorada';end if;
end;$$;
rollback;
