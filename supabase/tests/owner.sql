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
rollback;
