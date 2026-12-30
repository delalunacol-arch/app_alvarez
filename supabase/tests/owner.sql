begin;
insert into auth.users(id,email,email_confirmed_at) values
('10000000-0000-0000-0000-000000000011','owner@raices.test',null),
('10000000-0000-0000-0000-000000000012','member@raices.test',null);
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000011',true);
select set_config('raices.home',public.create_family_with_admin('Familia ficticia')::text,true);
insert into public.personal_accounts(name,kind,opening) values('Demo','Banco',50000);
insert into public.personal_debts(name,amount,installment,rate,rate_kind,terms,cutoff,due) values('Deuda',50000,10000,0,'Mensual',5,current_date,current_date);
do $$
declare cash uuid; bank uuid; bill uuid; op uuid:=gen_random_uuid(); split_id uuid:=gen_random_uuid();
begin
 select id into strict cash from public.personal_accounts where name='Efectivo';
 select id into strict bank from public.personal_accounts where name='Demo';
 insert into public.personal_transactions(operation_id,kind,amount_cop,concept,account_id,destination_account_id)
 values(gen_random_uuid(),'transferencia',3000,'Traspaso',bank,cash);
 insert into public.personal_recurring_payments(name,amount,account_id,frequency,due,notice_days)
 values('Internet',10000,cash,'Mensual','2026-01-31',3) returning id into bill;
 perform public.wallet_payment(bill,'recurrente','2026-01-31',op,cash,10000);
 perform public.wallet_payment(bill,'recurrente','2026-01-31',op,cash,10000);
 if (select due from public.personal_recurring_payments where id=bill)<>'2026-02-28' or (select count(*) from public.personal_transactions)<>2 then raise exception 'Cobro repetido';end if;
 insert into public.personal_ious(name,concept,kind,original,amount,due) values('Nina','Cena','Cobrar',6000,6000,current_date) returning id into bill;
 perform public.wallet_payment(bill,'cuenta','6000',gen_random_uuid(),cash,2000);
 if not exists(select from public.personal_ious where status='parcial' and amount=4000) or not exists(select from public.personal_transactions where kind='ingreso' and amount_cop=2000) then raise exception 'Abono no registrado';end if;
 perform public.save_split(split_id,'Viaje',11000,'Exacto','Nina','{"Nina":5000,"Leo":6000}');
 if (select sum(amount) from public.split_shares where not paid)<>6000 or public.my_streak()<>1 then raise exception 'Reparto o racha incorrectos';end if;
end;$$;
reset role;
insert into public.family_memberships(family_id,user_id,role)
values(current_setting('raices.home')::uuid,'10000000-0000-0000-0000-000000000012','familiar_principal');
set local role authenticated;
select set_config('raices.second',public.new_family('Otro hogar')::text,true);
select set_config('raices.code',public.family_code(current_setting('raices.second')::uuid),true);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000012',true);
do $$begin
  if exists(select from public.personal_accounts where name='Demo') or exists(select from public.personal_debts) then raise exception 'Fuga de datos personales';end if;
  perform set_config('raices.own',public.create_family_with_admin('Hogar personal')::text,true);
  if public.current_household_role(current_setting('raices.own')::uuid) is distinct from 'admin' then raise exception 'Falta administrador';end if;
  begin
    perform public.family_code(current_setting('raices.home')::uuid);
    raise exception 'Un miembro obtuvo el código';
  exception when insufficient_privilege then null; end;
end;$$;
update public.profiles set avatar='11234',display_name='Nina' where user_id=auth.uid();
insert into public.chat_messages(family_id,body) values(current_setting('raices.home')::uuid,'Hola');
reset role;
insert into auth.users(id,email,email_confirmed_at) values('10000000-0000-0000-0000-000000000013','other@raices.test',null);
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
select public.seed_local_wallet();
select public.seed_local_wallet();
do $$begin
 if (select count(*) from public.personal_transactions)<>3 then raise exception 'Datos demo duplicados';end if;
end;$$;
reset role;
update public.receipts set evidence_expires_at=now()-interval '1 day',hold_evidence=true;
do $$begin
 if exists(select from public.cleanup_candidates(false)) then raise exception 'Retención ignorada';end if;
end;$$;
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000011',true);
select set_config('raices.bank',(select id::text from public.personal_accounts where name='Demo'),true);
do $$
declare f uuid:=current_setting('raices.home')::uuid; e uuid; p uuid;
begin
 insert into public.activities(family_id,kind,title,description,target) values(f,'evento','Carrera','De prueba',25000) returning id into e;
 insert into public.household_purposes(family_id,title,budget_cop,target_date) values(f,'Viaje',50000,current_date) returning id into p;
 perform set_config('raices.event',e::text,true);
 perform set_config('raices.goal',p::text,true);
end;$$;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000012',true);
do $$
declare e uuid:=current_setting('raices.event')::uuid; p uuid:=current_setting('raices.goal')::uuid;
 cash uuid:=(select id from public.personal_accounts limit 1); op uuid:=gen_random_uuid(); c uuid;
begin
 insert into public.event_reactions(event_id,reaction) values(e,'like');
 update public.event_reactions set reaction='love' where event_id=e;
 if not exists(select from public.event_reactions where reaction='love') then raise exception 'No cambió la reacción';end if;
 delete from public.event_reactions where event_id=e;
 begin
  perform public.contribute_to_event(op,e,current_setting('raices.bank')::uuid,25000);
  raise exception 'Cuenta ajena';
 exception when insufficient_privilege then null; end;
 begin
  perform public.contribute_to_event(op,e,cash,25000,true);
  raise exception 'Se aceptó un comprobante inexistente';
 exception when no_data_found then null; end;
 if exists(select from public.personal_transactions where operation_id=op) then raise exception 'Descuento sin aporte';end if;
 perform public.contribute_to_event(op,e,cash,25000);
 perform public.contribute_to_event(op,e,cash,25000);
 if not exists(select from public.activities where id=e and done and collected=25000) then raise exception 'Total incorrecto';end if;
 delete from public.personal_transactions where operation_id=op;
 if found then raise exception 'Eliminó un aporte confirmado';end if;
 update public.personal_transactions set amount_cop=1 where operation_id=op;
 if found then raise exception 'Cambió un aporte confirmado';end if;
 if not public.contribute_to_purpose(gen_random_uuid(),p,cash,50000) then raise exception 'Meta sin cumplir';end if;
 if (select sum(amount_cop) from public.personal_transactions where linked_kind in ('evento','proposito')) <>75000 then raise exception 'Débito incorrecto';end if;
 perform public.save_concept(null,'Café','Café','Bosque',current_date,50000);
 select id into strict c from public.personal_categories where name='Café';
 insert into public.personal_transactions(operation_id,kind,amount_cop,concept,category_id) values(gen_random_uuid(),'gasto',1200,'Tinto',c);
 perform public.remove_concept(c);
 if not exists(select from public.personal_transactions where concept='Tinto' and category_id is null) then raise exception 'Gasto perdido';end if;
 update public.personal_transactions set amount_cop=1300 where concept='Tinto';
 delete from public.personal_transactions where concept='Tinto' and amount_cop=1300;
 if not found then raise exception 'No pudo corregir y borrar su gasto';end if;
end;$$;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000011',true);
do $$begin
 if (select count(*) from public.notifications where message='Nina te aportó COP 25.000 en Carrera')<>1
 or not exists(select from public.notifications where message='Nina te aportó COP 50.000 en Viaje') then raise exception 'Avisos incorrectos';end if;
end;$$;
reset role;
update public.family_memberships set role='familiar_secundario' where user_id='10000000-0000-0000-0000-000000000012' and family_id=current_setting('raices.home')::uuid;
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000012',true);
do $$begin
 if exists(select from public.household_purposes) or exists(select from public.purpose_contributions) or exists(select from public.household_movements)
 then raise exception 'Invitado ve la economía interna';end if;
 begin
  perform public.contribute_to_purpose(gen_random_uuid(),current_setting('raices.goal')::uuid,(select id from public.personal_accounts limit 1),1);
  raise exception 'Invitado aportó a una meta privada';
 exception when insufficient_privilege then null; end;
end;$$;
rollback;
