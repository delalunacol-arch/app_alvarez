-- Operador en el editor SQL. Reemplazar ambos valores después de verificar la identidad.
-- No se publica una función de autoalta. Solo admite cuentas confirmadas sin hogar.
do $$
declare
  correo text := 'admin-a@raices.test';
  nombre text := 'Hogar de prueba';
  usuario uuid;
  hogar uuid;
begin
  select id into strict usuario from auth.users
   where lower(email)=lower(btrim(correo)) and email_confirmed_at is not null for update;
  if exists(select 1 from public.family_memberships where user_id=usuario and revoked_at is null)
    or exists(select 1 from public.membership_requests where user_id=usuario and status='pendiente')
  then raise exception 'La cuenta ya tiene un hogar o una solicitud pendiente.'; end if;
  insert into public.families(name) values(nombre) returning id into hogar;
  insert into public.family_memberships(family_id,user_id,role) values(hogar,usuario,'admin');
  insert into public.membership_audit(family_id,user_id,actor_id,new_role) values(hogar,usuario,usuario,'admin');
end;
$$;
