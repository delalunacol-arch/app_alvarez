begin;

alter table public.activities add column description text not null default '' check(length(description)<=2000);
grant insert(description) on public.activities to authenticated;
alter table public.notifications add column message text;
alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add check(kind in ('mensaje','solicitud','aprobada','rechazada','alarma','evento','proposito'));
create policy contribution_notice on public.notifications for select to authenticated
 using(recipient_id=auth.uid() and message is not null and (
   (kind='evento' and public.current_household_role(family_id) is not null)
   or (kind='proposito' and public.current_household_role(family_id) in ('admin','familiar_principal'))));
alter table public.event_contributions add column has_receipt boolean not null default true;
create policy event_creator_read on public.event_contributions for select to authenticated
 using (exists(select from public.activities a where a.id=activity_id and a.creator=auth.uid()));

create table public.event_reactions (
 event_id uuid not null references public.activities on delete cascade,
 user_id uuid not null default auth.uid() references auth.users on delete cascade,
 reaction text not null check(reaction in ('like','love','support','strong','sad')),
 primary key(event_id,user_id)
);
alter table public.event_reactions enable row level security;
revoke all on public.event_reactions from public,anon,authenticated;
grant select,insert,delete,update(reaction,event_id,user_id) on public.event_reactions to authenticated;
create policy read_reactions on public.event_reactions for select to authenticated using(
 exists(select from public.activities a where a.id=event_id and a.kind='evento'));
create policy own_reactions on public.event_reactions for all to authenticated using(
 user_id=auth.uid() and exists(select from public.activities a where a.id=event_id and a.kind='evento'))
 with check(user_id=auth.uid() and exists(select from public.activities a where a.id=event_id and a.kind='evento'));

create table public.household_purposes (
 id uuid primary key default gen_random_uuid(),
 family_id uuid not null references public.families,
 creator_id uuid not null default auth.uid() references auth.users,
 title text not null check(length(btrim(title)) between 1 and 140),
 description text not null default '' check(length(description)<=2000),
 image_path text, budget_cop bigint not null check(budget_cop between 1 and 9007199254740991),
 collected_cop bigint not null default 0 check(collected_cop>=0),
 target_date date not null, status text not null default 'activo' check(status in ('activo','cumplido')),
 unique(family_id,id),
 check(image_path is null or image_path like family_id::text||'/'||creator_id::text||'/%')
);
create table public.purpose_contributions (
 id uuid primary key, family_id uuid not null, purpose_id uuid not null,
 author uuid not null references auth.users, amount bigint not null check(amount between 1 and 9007199254740991),
 day date not null,foreign key(family_id,purpose_id) references public.household_purposes(family_id,id)
);
create index purpose_month on public.purpose_contributions(family_id,day);
alter table public.household_purposes enable row level security;
alter table public.purpose_contributions enable row level security;
revoke all on public.household_purposes,public.purpose_contributions from public,anon,authenticated;
grant select on public.household_purposes,public.purpose_contributions to authenticated;
grant insert(family_id,title,description,image_path,budget_cop,target_date) on public.household_purposes to authenticated;
create policy internal_read on public.household_purposes for select to authenticated
 using(public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy internal_create on public.household_purposes for insert to authenticated
 with check(creator_id=auth.uid() and public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy internal_read on public.purpose_contributions for select to authenticated
 using(public.current_household_role(family_id) in ('admin','familiar_principal'));

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('raices-purposes','raices-purposes',false,358400,array['image/jpeg']);
create policy purpose_image on storage.objects for select to authenticated using(
 bucket_id='raices-purposes' and exists(select from public.household_purposes h where h.image_path=storage.objects.name));
create policy purpose_upload on storage.objects for insert to authenticated with check(
 bucket_id='raices-purposes' and split_part(name,'/',2)=auth.uid()::text and
 exists(select from public.family_memberships m where m.user_id=auth.uid() and m.family_id::text=split_part(name,'/',1)
 and m.revoked_at is null and m.role in ('admin','familiar_principal')));

do $$begin
 if exists(select from pg_publication where pubname='supabase_realtime' and not puballtables) then
  alter publication supabase_realtime add table public.event_reactions, public.household_purposes;
 end if;
end;$$;

-- La contrapartida de una colaboración se conserva incluso después de dejar el grupo.
alter table public.personal_transactions add column linked_kind text check(linked_kind in ('hogar','evento','proposito'));
update public.personal_transactions t set linked_kind='hogar'
 from public.household_movements m where m.pocket and m.id=t.operation_id and m.author=t.user_id;
create policy manual_update on public.personal_transactions as restrictive for update to authenticated
 using(linked_kind is null) with check(linked_kind is null);
create policy manual_delete on public.personal_transactions as restrictive for delete to authenticated using(linked_kind is null);
grant update(category_id,notes,transfer_reference,account_id) on public.personal_transactions to authenticated;
grant delete on public.personal_accounts, public.personal_categories, public.personal_budgets,
 public.personal_recurring_payments, public.personal_goals, public.personal_debts, public.personal_ious,
 public.personal_preferences,public.split_expenses,public.split_shares to authenticated;
-- Borrar un concepto conserva los movimientos y sus importes.
create function public.remove_concept(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform 1 from public.personal_categories where user_id=auth.uid() and id=p_id for update;
 if not found then raise exception 'Concepto no disponible'; end if;
 update public.personal_transactions set category_id=null where user_id=auth.uid() and category_id=p_id;
 delete from public.personal_budgets where user_id=auth.uid() and category_id=p_id;
 delete from public.personal_categories where user_id=auth.uid() and id=p_id;
end;$$;

create function public.save_concept(p_id uuid,p_name text,p_icon text,p_color text,p_period date,p_limit bigint)
returns void language plpgsql security invoker set search_path='' as $$
begin
 if p_id is null then
  insert into public.personal_categories(name,icon,color) values(btrim(p_name),p_icon,p_color) returning id into p_id;
 else
  update public.personal_categories set name=btrim(p_name),icon=p_icon,color=p_color where id=p_id and user_id=auth.uid();
  if not found then raise exception 'Concepto no disponible';end if;
 end if;
 insert into public.personal_budgets(category_id,period,amount) values(p_id,date_trunc('month',p_period)::date,p_limit)
 on conflict(user_id,period,category_id) do update set amount=excluded.amount;
end;$$;

-- Cierra la vía anterior de aportes sin cargo y conserva el responsable de cada servicio.
create or replace function public.record_operation(p_id uuid,p_family uuid,p_kind text,p_amount bigint,p_category text,p_concept text,p_evidence text,p_note text,p_pocket boolean default false,p_activity uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); role_name text:=public.current_household_role(p_family); d date:=(now() at time zone 'America/Bogota')::date;
 obj text:=p_family::text||'/'||uid::text||'/'||p_id::text||'.jpg'; n int; activity public.activities%rowtype;
begin
 if role_name is null or role_name='familiar_secundario' or p_kind='evento' then raise exception 'Acceso denegado';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 if exists(select from public.receipts where id=p_id and author=uid and family_id=p_family) then return;end if;
 select (metadata->>'size')::integer into strict n from storage.objects where bucket_id='raices-evidence' and name=obj and metadata->>'mimetype'='image/jpeg';
 if p_activity is not null then
 select * into strict activity from public.activities where id=p_activity and family_id=p_family and not done for update;
 if (activity.kind='evento' and p_kind<>'evento') or (activity.kind<>'evento' and p_kind<>'gasto') then raise exception 'Operación incompatible';end if;
 end if;
 insert into public.receipts(id,family_id,author,path,bytes,evidence_type,note,evidence_expires_at) values(p_id,p_family,uid,obj,n,p_evidence,p_note,(date_trunc('month',d::timestamp)+interval '1 month 7 days') at time zone 'America/Bogota');
 insert into public.household_movements(id,family_id,author,kind,amount,category,concept,day,pocket,activity_id) values(p_id,p_family,uid,p_kind,p_amount,p_category,p_concept,d,p_pocket,p_activity);
 if p_pocket then
 if p_kind<>'aporte' then raise exception 'Debe ser aporte';end if;
 insert into public.personal_transactions(user_id,operation_id,kind,amount_cop,concept,linked_kind) values(uid,p_id,'gasto',p_amount,'Aporte al hogar','hogar');
 end if;
 if p_activity is not null then
 update public.activities set done=true where id=p_activity;
 if activity.recurrence<>'ninguna' then
 insert into public.activities(family_id,creator,kind,title,due,recurrence,responsible) values(p_family,uid,activity.kind,activity.title,(activity.due+case when activity.recurrence='mensual' then interval '1 month' else interval '7 days' end)::date,activity.recurrence,activity.responsible);
 end if;end if;
end;$$;


create policy keep_default_cash on public.personal_accounts as restrictive for delete to authenticated
 using(kind<>'Efectivo' or name<>'Efectivo');

-- La cuenta de origen nunca se guarda en las tablas compartidas.
create function raices_private.contribute(p_id uuid,p_item uuid,p_account uuid,p_amount bigint,p_event boolean,p_receipt boolean)
returns boolean language plpgsql security definer set search_path='' as $$
declare
 uid uuid:=auth.uid(); f uuid; owner_id uuid; label text; finished boolean; active boolean;
 source_kind text:=case when p_event then 'evento' else 'proposito' end;
 d date:=(now() at time zone 'America/Bogota')::date;
 obj text; n int; available numeric; person text; formatted text;
begin
 if uid is null or p_amount is null or p_amount not between 1 and 9007199254740991 or p_id is null then
  raise exception 'Monto o sesión no válidos';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 if p_event then
  select family_id,creator,title,not done into f,owner_id,label,active
    from public.activities where id=p_item and kind='evento' for update;
 else
  select family_id,creator_id,title,status='activo' into f,owner_id,label,active
    from public.household_purposes where id=p_item for update;
 end if;
 if f is null or not exists(select from public.family_memberships m where m.family_id=f and m.user_id=uid
     and m.revoked_at is null and (p_event or m.role in ('admin','familiar_principal')) for share)
 then raise exception using errcode='42501',message='Sin acceso a este aporte.';end if;
 if exists(select from public.personal_transactions where user_id=uid and operation_id=p_id
    and linked_kind=source_kind and account_id=p_account and amount_cop=p_amount)
   and ((p_event and exists(select from public.event_contributions where id=p_id and activity_id=p_item and author=uid))
     or (not p_event and exists(select from public.purpose_contributions where id=p_id and purpose_id=p_item and author=uid))) then
  return not active;
 end if;
 if not active then raise exception 'Esta meta ya se cumplió.';end if;
 select opening into available from public.personal_accounts where id=p_account and user_id=uid for update;
 if not found then raise exception using errcode='42501',message='Cuenta personal no disponible.';end if;
 select available+coalesce(sum(case when destination_account_id=p_account or kind='ingreso' then amount_cop else -amount_cop end),0)
 into available from public.personal_transactions where user_id=uid and (account_id=p_account or destination_account_id=p_account);
 if available<p_amount then raise exception 'Saldo insuficiente en la cuenta seleccionada.';end if;
 insert into public.personal_transactions(user_id,operation_id,kind,amount_cop,transaction_date,concept,account_id,linked_kind)
 values(uid,p_id,'gasto',p_amount,d,case when p_event then 'Evento · ' else 'Propósito · ' end||label,p_account,source_kind);
 if p_event then
  if p_receipt then
   obj:=f::text||'/'||uid::text||'/'||p_id::text||'.jpg';
   select (metadata->>'size')::integer into strict n from storage.objects where bucket_id='raices-evidence' and name=obj and metadata->>'mimetype'='image/jpeg';
   insert into public.receipts(id,family_id,author,path,bytes,evidence_type,note,evidence_expires_at)
   values(p_id,f,uid,obj,n,'evidencia_alternativa','Comprobante de aporte',(date_trunc('month',d::timestamp)+interval '1 month 7 days') at time zone 'America/Bogota');
  end if;
  insert into public.event_contributions(id,family_id,activity_id,author,amount,day,has_receipt)
    values(p_id,f,p_item,uid,p_amount,d,p_receipt);
  update public.activities set collected=collected+p_amount,done=target>0 and collected+p_amount>=target
   where id=p_item returning done into finished;
 else
  insert into public.purpose_contributions(id,family_id,purpose_id,author,amount,day) values(p_id,f,p_item,uid,p_amount,d);
  update public.household_purposes set collected_cop=collected_cop+p_amount,
   status=case when collected_cop+p_amount>=budget_cop then 'cumplido' else 'activo' end
   where id=p_item returning status='cumplido' into finished;
 end if;
 select display_name into person from public.profiles where user_id=uid;
 formatted:=replace(to_char(p_amount,'FM999,999,999,999,999,990'),',','.');
 if exists(select from public.family_memberships where family_id=f and user_id=owner_id and revoked_at is null
     and (p_event or role in ('admin','familiar_principal'))) then
  insert into public.notifications(family_id,recipient_id,sender_id,kind,message)
  values(f,owner_id,uid,source_kind,coalesce(person,'Un integrante')||' te aportó COP '||formatted||' en '||label);
 end if;
 return finished;
end;$$;
revoke all on function raices_private.contribute(uuid,uuid,uuid,bigint,boolean,boolean) from public,anon,authenticated;
create function public.contribute_to_event(p_id uuid,p_event uuid,p_account uuid,p_amount bigint,p_receipt boolean default false)
returns boolean language sql security definer set search_path='' as $$
 select raices_private.contribute(p_id,p_event,p_account,p_amount,true,p_receipt)
$$;
create function public.contribute_to_purpose(p_id uuid,p_purpose uuid,p_account uuid,p_amount bigint)
returns boolean language sql security definer set search_path='' as $$
 select raices_private.contribute(p_id,p_purpose,p_account,p_amount,false,false)
$$;
revoke all on function public.contribute_to_event(uuid,uuid,uuid,bigint,boolean),public.contribute_to_purpose(uuid,uuid,uuid,bigint),
 public.remove_concept(uuid),public.save_concept(uuid,text,text,text,date,bigint) from public,anon;
grant execute on function public.contribute_to_event(uuid,uuid,uuid,bigint,boolean),public.contribute_to_purpose(uuid,uuid,uuid,bigint),
 public.remove_concept(uuid),public.save_concept(uuid,text,text,text,date,bigint) to authenticated;
commit;
