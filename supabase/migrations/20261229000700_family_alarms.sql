begin;
create table public.family_alarms(
 id uuid primary key default gen_random_uuid(), family_id uuid not null references public.families,sender_id uuid not null default auth.uid() references auth.users,
 target_user_id uuid references auth.users,target_scope text not null check(target_scope in ('usuario','familia_principal','todos')),
 title text not null check(length(trim(title)) between 1 and 100), message text not null check(length(message)<=600),
 urgency text not null check(urgency in ('suave','importante','urgente')),
 sound_key text generated always as (case urgency when 'urgente' then 'alarm_urgent' when 'importante' then 'alarm_important' else 'alarm_soft' end) stored,
 status text not null default 'activa' check(status in ('activa','vista','atendida','cancelada')),quick_reply text,scheduled_for timestamptz not null default now(),acknowledged_at timestamptz,created_at timestamptz not null default now(),
 check((target_scope='usuario')=(target_user_id is not null)));
create table public.alarm_recipients(alarm_id uuid references public.family_alarms, user_id uuid references auth.users,acknowledged_at timestamptz, quick_reply text, primary key(alarm_id,user_id));
alter table public.family_alarms enable row level security;alter table public.alarm_recipients enable row level security;
revoke all on public.family_alarms,public.alarm_recipients from public,anon,authenticated;
grant select on public.family_alarms,public.alarm_recipients to authenticated;
grant insert(family_id,target_scope,target_user_id,title,message,urgency,scheduled_for) on public.family_alarms to authenticated;
create policy own_delivery on public.alarm_recipients for select using(user_id=auth.uid());
create policy alarm_read on public.family_alarms for select using(public.current_household_role(family_id) is not null and
(sender_id=auth.uid() or public.current_household_role(family_id)='admin' or (exists(select from public.alarm_recipients r where r.alarm_id=id and r.user_id=auth.uid()) and (target_scope<>'familia_principal' or public.current_household_role(family_id) in ('admin','familiar_principal')))));
create policy alarm_send on public.family_alarms for insert with check(public.current_household_role(family_id) is not null and sender_id=auth.uid());
create function raices_private.deliver_alarm() returns trigger language plpgsql security definer set search_path='' as $$begin
 insert into public.alarm_recipients(alarm_id,user_id) select new.id,user_id from public.family_memberships
 where family_id=new.family_id and revoked_at is null and user_id<>new.sender_id and (new.target_scope='todos' or new.target_user_id=user_id or (new.target_scope='familia_principal' and role in ('admin','familiar_principal')));
 if not found then raise exception 'No hay destinatarios activos';end if;
 insert into public.notifications(family_id,recipient_id,sender_id,kind) select new.family_id,user_id,new.sender_id,'alarma' from public.alarm_recipients where alarm_id=new.id;
 return new;end;$$;
create trigger alarm_delivery after insert on public.family_alarms for each row execute function raices_private.deliver_alarm();
create function public.answer_alarm(p_id uuid,p_reply text) returns void language plpgsql security definer set search_path='' as $$
declare a public.family_alarms%rowtype;begin
 select * into strict a from public.family_alarms where id=p_id for update;
 if public.current_household_role(a.family_id) is null or a.status in ('cancelada','atendida') then raise exception 'Alarma inactiva';end if;
 if p_reply='cancelar' and a.sender_id=auth.uid() then update public.family_alarms set status='cancelada' where id=p_id;return;end if;
 if a.scheduled_for>now() or (a.target_scope='familia_principal' and public.current_household_role(a.family_id)='familiar_secundario') or p_reply not in ('Entendido','Voy en camino','Responder en el chat') then raise exception 'Respuesta no válida';end if;
 update public.alarm_recipients set acknowledged_at=now(),quick_reply=p_reply where alarm_id=p_id and user_id=auth.uid() and acknowledged_at is null;
 if not found then raise exception 'No hay entrega pendiente';end if;
 update public.family_alarms set status=case when exists(select from public.alarm_recipients where alarm_id=p_id and acknowledged_at is null) then 'vista' else 'atendida' end,quick_reply=p_reply,acknowledged_at=now() where id=p_id;
 end;$$;
create function public.alarm_contacts(p_family uuid) returns table(user_id uuid,display_name text) language sql stable security definer set search_path='' as $$
select m.user_id,coalesce(p.display_name,'Integrante '||left(m.user_id::text,4)) from public.family_memberships m join public.profiles p using(user_id)
where m.family_id=p_family and m.revoked_at is null and m.user_id<>auth.uid() and public.current_household_role(p_family) is not null order by 2;$$;
revoke all on function raices_private.deliver_alarm(),public.answer_alarm(uuid,text),public.alarm_contacts(uuid) from public,anon,authenticated;
grant execute on function public.answer_alarm(uuid,text),public.alarm_contacts(uuid) to authenticated;
create index alarms_by_family on public.family_alarms(family_id,scheduled_for);
do $$begin if exists(select from pg_publication where pubname='supabase_realtime' and not puballtables) then alter publication supabase_realtime add table public.family_alarms;end if;end;$$;
commit;
