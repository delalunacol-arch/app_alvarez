import { readdir, readFile, writeFile } from 'node:fs/promises';

const dir = new URL('../supabase/migrations/',import.meta.url);
const files = (await readdir(dir)).filter(name => name.endsWith('.sql')).sort();
const schema = (await Promise.all(files.map(async name =>
  '-- ' + name + '\n' + (await readFile(new URL(name, dir), 'utf8')).trim()
))).join('\n\n').replaceAll('\r\n','\n') + '\n';
const target = new URL('../schema.sql', dir);
if (process.argv.includes('--check')) {
  if ((await readFile(target,'utf8')).replaceAll('\r\n','\n') !== schema) {
    throw new Error('Actualiza el esquema con node scripts/schema.mjs');
  }
} else {
  await writeFile(target,schema);
}
