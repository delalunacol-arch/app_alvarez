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
