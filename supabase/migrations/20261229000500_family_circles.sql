begin;

-- Solo el propietario puede administrar más de una familia.
create unique index one_regular_household on public.family_memberships(user_id)
  where revoked_at is null and role <> 'admin';
drop index public.family_memberships_one_active;

alter table public.profiles add column avatar text not null default '12001'
  check (avatar ~ '^[0-4]{5}$');
grant update(avatar) on public.profiles to authenticated;

create table raices_private.group_codes (
  family_id uuid primary key references public.families(id) on delete cascade,
  code text not null unique default upper(left(replace(gen_random_uuid()::text,'-',''),16))
);
revoke all on raices_private.group_codes from public,anon,authenticated;
alter table raices_private.group_codes enable row level security;
insert into raices_private.group_codes(family_id) select id from public.families;

create function public.new_family(p_name text) returns uuid
language plpgsql security definer set search_path='' as $$
declare home uuid;
begin
  if not exists(select 1 from raices_private.owner_config where account_id=auth.uid()) then
    raise exception using errcode='42501',message='Solo el administrador puede crear grupos.';
  end if;
  if exists(select 1 from public.families where lower(name)=lower(btrim(p_name))) then
    raise exception using errcode='22023',message='Ya existe una familia con ese nombre.';
  end if;
  insert into public.families(name) values(btrim(p_name)) returning id into home;
  insert into public.family_memberships(family_id,user_id,role) values(home,auth.uid(),'admin');
  insert into public.membership_audit(family_id,user_id,actor_id,new_role) values(home,auth.uid(),auth.uid(),'admin');
  insert into raices_private.group_codes(family_id) values(home);
  return home;
end;
$$;

create function public.family_code(p_family_id uuid,p_rotate boolean default false) returns text
language plpgsql security definer set search_path='' as $$
begin
  perform 1 from public.families where id=p_family_id for update;
  if public.current_household_role(p_family_id) is distinct from 'admin' then
    raise exception using errcode='42501',message='Solo el administrador puede ver el código.';
  end if;
  insert into raices_private.group_codes(family_id) values(p_family_id) on conflict do nothing;
  if p_rotate then update raices_private.group_codes set code=default where family_id=p_family_id; end if;
  return (select code from raices_private.group_codes where family_id=p_family_id);
end;
$$;

-- El código compartido genera una solicitud individual. Las invitaciones anteriores siguen vigentes.
create or replace function public.request_household_access(p_token text) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  token text := upper(regexp_replace(p_token,'[[:space:]-]','','g'));
  home uuid;
  recipient text;
  issuer uuid;
  ticket uuid;
begin
  if length(token)<>16 then return public.redeem_household_invitation(p_token); end if;
  select lower(email) into recipient from auth.users where id=auth.uid() and email_confirmed_at is not null for update;
  if recipient is null then raise exception using errcode='42501',message='Confirma tu correo.'; end if;
  select f.id into home from public.families f join raices_private.group_codes g on g.family_id=f.id
    where g.code=token for update of f;
  if home is null or not exists(select 1 from raices_private.group_codes where code=token and family_id=home) then
    raise exception using errcode='22023',message='Código familiar incorrecto o reemplazado.';
  end if;
  if exists(select 1 from public.membership_requests where user_id=auth.uid() and family_id=home and status='pendiente') then
    return home;
  end if;
  if exists(select 1 from public.family_memberships where user_id=auth.uid() and revoked_at is null)
    or exists(select 1 from public.membership_requests where user_id=auth.uid() and status='pendiente') then
    raise exception using errcode='23505',message='Ya tienes un hogar o una solicitud pendiente.';
  end if;
  select user_id into strict issuer from public.family_memberships where family_id=home and role='admin' and revoked_at is null;
  insert into raices_private.family_invitations(family_id,recipient_email,token_digest,role,issued_by,expires_at,redeemed_by,redeemed_at)
    values(home,recipient,sha256(convert_to(gen_random_uuid()::text,'UTF8')),'familiar_principal',issuer,now(),auth.uid(),now())
    returning id into ticket;
  insert into public.membership_requests(invitation_id,family_id,user_id,email,role)
    values(ticket,home,auth.uid(),recipient,'familiar_principal');
  return home;
end;
$$;

create table public.chat_messages (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null,
  sender_id uuid not null default auth.uid(),
  body text not null check(char_length(btrim(body)) between 1 and 1500),
  created_at timestamptz not null default clock_timestamp(),
  foreign key(family_id,sender_id) references public.family_memberships(family_id,user_id)
);
create index chat_by_family on public.chat_messages(family_id,created_at desc);
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id),
  recipient_id uuid not null references auth.users(id),
  sender_id uuid not null references auth.users(id),
  kind text not null check(kind in ('mensaje','solicitud','aprobada','rechazada')),
  created_at timestamptz not null default clock_timestamp(),
  read_at timestamptz
);
create index alerts_by_person on public.notifications(recipient_id,created_at desc);
alter table public.chat_messages enable row level security;
alter table public.notifications enable row level security;
revoke all on public.chat_messages,public.notifications from public,anon,authenticated;
grant select on public.chat_messages,public.notifications to authenticated;
grant insert(family_id,body) on public.chat_messages to authenticated;
grant update(read_at) on public.notifications to authenticated;
create policy family_chat_read on public.chat_messages for select to authenticated
using (public.current_household_role(family_id) is not null);
create policy family_chat_write on public.chat_messages for insert to authenticated
with check (sender_id=auth.uid() and public.current_household_role(family_id) is not null);
create policy own_notifications on public.notifications for select to authenticated
using (recipient_id=auth.uid() and
  (kind in ('aprobada','rechazada') or (kind='mensaje' and public.current_household_role(family_id) is not null)
    or (kind='solicitud' and public.current_household_role(family_id)='admin')));
create policy mark_read on public.notifications for update to authenticated
using (recipient_id=auth.uid()) with check(recipient_id=auth.uid());

create function raices_private.send_alert() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='chat_messages' then
    insert into public.notifications(family_id,recipient_id,sender_id,kind)
    select new.family_id,user_id,new.sender_id,'mensaje' from public.family_memberships
      where family_id=new.family_id and revoked_at is null and user_id<>new.sender_id;
  elsif new.status='pendiente' then
    insert into public.notifications(family_id,recipient_id,sender_id,kind)
    select new.family_id,user_id,new.user_id,'solicitud' from public.family_memberships
      where family_id=new.family_id and revoked_at is null and role='admin';
  elsif new.status in ('aprobada','rechazada') then
    insert into public.notifications(family_id,recipient_id,sender_id,kind)
      values(new.family_id,new.user_id,new.decided_by,new.status);
  end if;
  return new;
end;
$$;
revoke all on function raices_private.send_alert() from public,anon,authenticated;
create trigger chat_alert after insert on public.chat_messages for each row execute function raices_private.send_alert();
create trigger request_alert after insert or update of status on public.membership_requests for each row execute function raices_private.send_alert();

-- Resolver el avatar vigente sin exponer el correo de Auth ni perfiles ajenos.
create function public.visible_avatars(p_ids uuid[]) returns table(user_id uuid,display_name text,avatar text)
language sql stable security definer set search_path='' as $$
 select p.user_id,coalesce(p.display_name,'Integrante'),p.avatar from public.profiles p
 where p.user_id=any(p_ids) and (p.user_id=auth.uid() or exists(
   select 1 from public.family_memberships m where m.user_id=p.user_id and m.revoked_at is null
    and public.current_household_role(m.family_id) is not null
 ) or exists(select 1 from public.notifications n where n.recipient_id=auth.uid() and n.sender_id=p.user_id
    and (n.kind in ('aprobada','rechazada') or (n.kind='solicitud' and public.current_household_role(n.family_id)='admin'))))
$$;

revoke all on function public.new_family(text),public.family_code(uuid,boolean),public.visible_avatars(uuid[]) from public,anon,authenticated;
grant execute on function public.new_family(text),public.family_code(uuid,boolean),public.visible_avatars(uuid[]) to authenticated;
do $$begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime' and not puballtables) then
   alter publication supabase_realtime add table public.chat_messages,public.notifications;
 end if;
end;$$;
commit;
