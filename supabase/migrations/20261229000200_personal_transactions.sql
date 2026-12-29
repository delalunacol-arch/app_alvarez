begin;

create type public.personal_transaction_kind as enum ('ingreso', 'gasto');

create table public.personal_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete restrict,
  operation_id uuid not null,
  kind public.personal_transaction_kind not null,
  amount_cop bigint not null check (amount_cop between 1 and 9007199254740991),
  transaction_date date not null default (now() at time zone 'America/Bogota')::date,
  concept text not null check (char_length(btrim(concept)) between 1 and 160),
  created_at timestamptz not null default now(),
  unique (user_id, operation_id)
);

create index personal_transactions_owner_date on public.personal_transactions
  (user_id, transaction_date desc, id);

alter table public.personal_transactions enable row level security;
revoke all on public.personal_transactions from public, anon, authenticated;
grant select, delete on public.personal_transactions to authenticated;
grant insert (operation_id, kind, amount_cop, transaction_date, concept),
  update (kind, amount_cop, transaction_date, concept)
  on public.personal_transactions to authenticated;

create policy personal_transactions_owner_select on public.personal_transactions
  for select to authenticated using (user_id = (select auth.uid()));
create policy personal_transactions_owner_insert on public.personal_transactions
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy personal_transactions_owner_update on public.personal_transactions
  for update to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
create policy personal_transactions_owner_delete on public.personal_transactions
  for delete to authenticated using (user_id = (select auth.uid()));

commit;
