begin;
create table public.activities(
 id uuid primary key default gen_random_uuid(), family_id uuid not null references public.families,
 creator uuid not null default auth.uid() references auth.users, kind text not null check(kind in ('evento','compra','servicio')),
 title text not null check(length(trim(title)) between 1 and 140), due date not null default current_date,
 recurrence text not null default 'ninguna' check(recurrence in ('ninguna','mensual','semanal')),
 target bigint not null default 0 check(target>=0), collected bigint not null default 0, done boolean not null default false,
 photo text, created_at timestamptz not null default now());
alter table public.activities add column picked boolean not null default false;
create function public.pick_item(p_id uuid,p_picked boolean) returns void language plpgsql security definer set search_path='' as $$begin
 update public.activities set picked=p_picked where id=p_id and kind='compra' and not done and public.current_household_role(family_id) is not null;
 if not found then raise exception 'Producto no disponible';end if;
end;$$;
revoke all on function public.pick_item(uuid,boolean) from public,anon;grant execute on function public.pick_item(uuid,boolean) to authenticated;
create table public.household_movements(
 id uuid primary key, family_id uuid not null references public.families, author uuid not null references auth.users,
 kind text not null check(kind in ('ingreso','aporte','gasto')), amount bigint not null check(amount between 1 and 9007199254740991),
 category text not null check(category in ('Mercado','Servicios','Transporte','Salud','Hogar','Emergencia','Otros')),
 concept text not null check(length(trim(concept)) between 1 and 160), day date not null, voided boolean default false not null,
 pocket boolean not null default false, activity_id uuid references public.activities, version integer not null default 1);
create index household_month on public.household_movements(family_id,day);
create table public.event_contributions(id uuid primary key,family_id uuid not null references public.families,activity_id uuid not null references public.activities,
 author uuid not null references auth.users,amount bigint not null check(amount between 1 and 9007199254740991),day date not null);
create table public.receipts(id uuid primary key,family_id uuid not null references public.families,author uuid not null references auth.users,
 path text unique, bytes integer not null check(bytes between 1 and 358400), evidence_type text not null check(evidence_type in ('factura_oficial','evidencia_alternativa')),
 note text,hold_evidence boolean not null default false,evidence_expires_at timestamptz not null,purged_at timestamptz,claim_at timestamptz,
 check(evidence_type='factura_oficial' or length(trim(coalesce(note,'')))>0));
create table public.family_plans(id uuid primary key default gen_random_uuid(),family_id uuid not null references public.families,
 period date not null,category text not null,limit_cop bigint not null check(limit_cop>0),saved bigint not null default 0 check(saved>=0),unique(family_id,period,category));
create table public.finance_audit(id uuid primary key default gen_random_uuid(),family_id uuid not null references public.families,actor uuid not null default auth.uid(),
 reason text not null,previous jsonb,current_value jsonb,created_at timestamptz not null default clock_timestamp());
create table public.monthly_archives(id uuid primary key default gen_random_uuid(),family_id uuid not null references public.families,period date not null,
 format text not null check(format in ('PDF','XLSX')),actor uuid not null default auth.uid(), created_at timestamptz not null default clock_timestamp(),images integer not null check(images>=0));
do $$declare t text;begin
 foreach t in array array['activities','household_movements','event_contributions','receipts','family_plans','finance_audit','monthly_archives'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select on public.%I to authenticated',t);
 end loop;
end;$$;
create policy shared on public.activities for select using(public.current_household_role(family_id) is not null);
grant insert(family_id,kind,title,due,recurrence,target,photo) on public.activities to authenticated;
create policy create_activity on public.activities for insert with check(public.current_household_role(family_id) is not null and creator=auth.uid());
create policy ledger on public.household_movements for select using(public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy evidence on public.receipts for select using(public.current_household_role(family_id)='admin' or (author=auth.uid() and (public.current_household_role(family_id) in ('admin','familiar_principal') or (public.current_household_role(family_id)='familiar_secundario' and exists(select from public.event_contributions e where e.id=receipts.id)))));
create policy contributions on public.event_contributions for select using(public.current_household_role(family_id)='admin' or (public.current_household_role(family_id) is not null and author=auth.uid()));
create policy planning on public.family_plans for select using(public.current_household_role(family_id) in ('admin','familiar_principal'));
create policy edit_plan on public.family_plans for all using(public.current_household_role(family_id)='admin') with check(public.current_household_role(family_id)='admin');
grant insert(family_id,period,category,limit_cop,saved),update(family_id,period,category,limit_cop,saved) on public.family_plans to authenticated;
create policy audit on public.finance_audit for select using(public.current_household_role(family_id)='admin');
create policy archives on public.monthly_archives for select using(public.current_household_role(family_id)='admin');
create policy export on public.monthly_archives for insert with check(public.current_household_role(family_id)='admin' and actor=auth.uid());
grant insert(family_id,period,format,images) on public.monthly_archives to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values
 ('raices-evidence','raices-evidence',false,358400,array['image/jpeg']),('raices-events','raices-events',false,358400,array['image/jpeg']);
create policy family_upload on storage.objects for insert to authenticated with check(
 bucket_id in ('raices-evidence','raices-events') and split_part(name,'/',2)=auth.uid()::text and public.current_household_role(split_part(name,'/',1)::uuid) is not null);
create policy family_image on storage.objects for select to authenticated using(
 (bucket_id='raices-events' and public.current_household_role(split_part(name,'/',1)::uuid) is not null)
 or (bucket_id='raices-evidence' and exists(select from public.receipts r where r.path=name)));
create function public.record_operation(p_id uuid,p_family uuid,p_kind text,p_amount bigint,p_category text,p_concept text,p_evidence text,p_note text,p_pocket boolean default false,p_activity uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); role_name text:=public.current_household_role(p_family); d date:=(now() at time zone 'America/Bogota')::date;
 obj text:=p_family::text||'/'||uid::text||'/'||p_id::text||'.jpg'; n int; activity public.activities%rowtype;
begin
 if role_name is null or (role_name='familiar_secundario' and p_kind<>'evento') then raise exception 'Acceso denegado';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 if exists(select from public.receipts where id=p_id and author=uid and family_id=p_family) then return;end if;
 select (metadata->>'size')::integer into strict n from storage.objects where bucket_id='raices-evidence' and name=obj and metadata->>'mimetype'='image/jpeg';
 if p_activity is not null then
 select * into strict activity from public.activities where id=p_activity and family_id=p_family and not done for update;
 if (activity.kind='evento' and p_kind<>'evento') or (activity.kind<>'evento' and p_kind<>'gasto') then raise exception 'Operación incompatible';end if;
 end if;
 insert into public.receipts(id,family_id,author,path,bytes,evidence_type,note,evidence_expires_at) values(p_id,p_family,uid,obj,n,p_evidence,p_note,(date_trunc('month',d::timestamp)+interval '1 month 7 days') at time zone 'America/Bogota');
 if p_kind='evento' then
 if activity.kind is distinct from 'evento' or p_pocket then raise exception 'Selecciona un evento';end if;
 insert into public.event_contributions values(p_id,p_family,p_activity,uid,p_amount,d);
 update public.activities set collected=collected+p_amount,done=target>0 and collected+p_amount>=target where id=p_activity;
 insert into public.notifications(family_id,recipient_id,sender_id,kind) select p_family,user_id,uid,'evento' from public.family_memberships where family_id=p_family and revoked_at is null and role in ('admin','familiar_principal') and user_id<>uid;
 else
 insert into public.household_movements(id,family_id,author,kind,amount,category,concept,day,pocket,activity_id) values(p_id,p_family,uid,p_kind,p_amount,p_category,p_concept,d,p_pocket,p_activity);
 if p_pocket then
 if p_kind<>'aporte' then raise exception 'Debe ser aporte';end if;
 insert into public.personal_transactions(user_id,operation_id,kind,amount_cop,concept) values(uid,p_id,'gasto',p_amount,'Aporte al hogar');
 end if;
 if p_activity is not null then
 update public.activities set done=true where id=p_activity;
 if activity.recurrence<>'ninguna' then
 insert into public.activities(family_id,creator,kind,title,due,recurrence) values(p_family,uid,activity.kind,activity.title,(activity.due+case when activity.recurrence='mensual' then interval '1 month' else interval '7 days' end)::date,activity.recurrence);
 end if;end if;
 end if;
end;$$;
create function public.correct_operation(p_id uuid,p_version int,p_amount bigint,p_concept text,p_void boolean,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare old public.household_movements%rowtype; updated public.household_movements%rowtype;begin
 select * into strict old from public.household_movements where id=p_id for update;
 if public.current_household_role(old.family_id) is distinct from 'admin' or old.version<>p_version or old.voided or length(trim(coalesce(p_reason,'')))=0 or (old.pocket and (p_void or p_amount<>old.amount)) then raise exception 'Corrección no autorizada o versión anterior';end if;
 update public.household_movements set amount=p_amount,concept=p_concept,voided=p_void,version=version+1 where id=p_id returning * into updated;
 insert into public.finance_audit(family_id,reason,previous,current_value) values(old.family_id,p_reason,to_jsonb(old),to_jsonb(updated));
 end;$$;
create function public.hold_receipt(p_id uuid,p_hold boolean,p_reason text) returns void language plpgsql security definer set search_path='' as $$
declare r public.receipts%rowtype;begin
 select * into strict r from public.receipts where id=p_id for update;
 if public.current_household_role(r.family_id) is distinct from 'admin' or r.path is null or r.claim_at is not null or length(trim(coalesce(p_reason,'')))=0 then raise exception 'Retención no disponible';end if;
 update public.receipts set hold_evidence=p_hold where id=p_id;
 insert into public.finance_audit(family_id,reason,previous,current_value) values(r.family_id,p_reason,jsonb_build_object('id',p_id,'hold',r.hold_evidence),jsonb_build_object('hold',p_hold));
end;$$;
do $$declare f regprocedure;begin for f in select oid::regprocedure from pg_proc where pronamespace='public'::regnamespace and proname in ('record_operation','correct_operation','hold_receipt') loop
 execute format('revoke all on function %s from public,anon',f);execute format('grant execute on function %s to authenticated',f);end loop;end;$$;
alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add check(kind in ('mensaje','solicitud','aprobada','rechazada','alarma','evento'));
create policy activity_notice on public.notifications for select using(recipient_id=auth.uid() and ((kind='alarma' and public.current_household_role(family_id) is not null) or (kind='evento' and public.current_household_role(family_id) in ('admin','familiar_principal'))));
do $$begin if exists(select from pg_publication where pubname='supabase_realtime' and not puballtables) then alter publication supabase_realtime add table public.activities;end if;end;$$;
commit;
