-- Solo desarrollo local. Ejecutar como usuario de prueba autenticado con la función habilitada en local.
create or replace function public.seed_local_wallet() returns void language plpgsql security invoker set search_path='' as $$
declare cash uuid; cat uuid;
begin
 select id into strict cash from public.personal_accounts where user_id=auth.uid() and name='Efectivo';
 insert into public.personal_categories(name) values('Mercado demo') on conflict(user_id,name) do nothing;
 select id into cat from public.personal_categories where user_id=auth.uid() and name='Mercado demo';
 insert into public.personal_transactions(operation_id,kind,amount_cop,concept,account_id,category_id)
 values ('adca8701-ac88-4d16-b2d8-17f900008120','ingreso',900000,'Ingreso de prueba',cash,null),
 ('adca8701-ac88-4d16-b2d8-17f900008121','gasto',85000,'Mercado de prueba',cash,cat)
 on conflict(user_id,operation_id) do nothing;
 insert into public.personal_budgets(category_id,period,amount)
 values(cat,date_trunc('month',now() at time zone 'America/Bogota')::date,100000) on conflict do nothing;
end;$$;
revoke all on function public.seed_local_wallet() from public,anon;
grant execute on function public.seed_local_wallet() to authenticated;
