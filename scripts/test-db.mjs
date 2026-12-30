import { PGlite } from '@electric-sql/pglite';
import { readFile, readdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const project = fileURLToPath(new URL('../', import.meta.url));
const db = await PGlite.create();
try {
  await db.exec(`
    create role anon;
    create role authenticated;
    create schema auth;
    create table auth.users (
      id uuid primary key,
      email text,
      email_confirmed_at timestamptz
    );
    create function auth.uid() returns uuid language sql stable as
      'select nullif(current_setting(''request.jwt.claim.sub'', true), '''')::uuid';
    grant usage on schema auth to public;
  `);
  const dir = resolve(project, 'supabase/migrations');
  for (const file of (await readdir(dir)).sort()) {
    await db.exec(await readFile(resolve(dir, file), 'utf8'));
    console.log('Migración aplicada:', file);
  }
  await db.exec(await readFile(resolve(project, 'supabase/tests/access.sql'), 'utf8'));
  await db.exec(await readFile(resolve(project, 'supabase/tests/owner.sql'), 'utf8'));
  console.log('Administrador único y correo confirmado verificados.');
  console.log('Pruebas de roles, invitaciones y bolsillo aprobadas en PostgreSQL (PGlite).');
} finally {
  await db.close();
}
