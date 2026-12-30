import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

// Ejecutar solo en la instancia local desechable del flujo de integración.
const cli = process.platform === 'win32' ? 'npx.cmd' : 'npx';
const settings = JSON.parse(execFileSync(cli, ['--yes','supabase@3.8.0','status','-o','json'],
  {encoding:'utf8',shell:process.platform==='win32'}));
const root = 'http://127.0.0.1:54321';
assert.equal(settings.API_URL, root);
const publicKey = settings.PUBLISHABLE_KEY || settings.ANON_KEY;
assert.ok(publicKey);
function sql(input) {
  execFileSync('docker', ['exec','-i','supabase_db_app_alvarez','psql',
    '-X','-v','ON_ERROR_STOP=1','-U','postgres','-d','postgres'], {input});
}
async function request(path, token, body, allowed=true) {
  const result = await fetch(root+path,{
    method:body?'POST':'GET',
    headers:{apikey:publicKey,'content-type':'application/json',
      ...(token?{Authorization:'Bearer '+token}:{})},
    body:body?JSON.stringify(body):undefined,
  });
  const text = await result.text();
  const data = text ? JSON.parse(text) : null;
  if(!allowed){
    assert.ok([400,401,403].includes(result.status),path+' debía ser denegada');
    return;
  }
  if(!result.ok)throw Error(path+' '+result.status+' '+data?.code+' '+data?.message);
  return data;
}
const rpc=(name,token,params,ok)=>request('/rest/v1/rpc/'+name,token,params,ok);
const rows=(query,token)=>request('/rest/v1/'+query,token);
async function account(name){
  const email=name+'@raices.test';
  const password=randomUUID()+'Ab1!';
  const session=await request('/auth/v1/signup',null,{email,password});
  assert.ok(session.access_token,'Usar Auth local con confirmación automática');
  return {email,token:session.access_token,id:session.user.id};
}
const admin=await account('admin-a');
const member=await account('miembro-a');
sql(readFileSync(new URL('../supabase/bootstrap.sql',import.meta.url),'utf8'));
const [home]=await rows('families?select=id',admin.token);
const code=await rpc('issue_household_invitation',admin.token,
  {p_family_id:home.id,p_email:member.email,p_role:'familiar_principal'});
await rpc('request_household_access',member.token,{p_token:code});
assert.deepEqual(await rows('families?select=id',member.token),[]);
const [pending]=await rows('membership_requests?select=id,role,status,email',admin.token);
assert.equal(pending.email,member.email);
assert.equal(pending.status,'pendiente');
const decision={p_request_id:pending.id,p_decision:'aprobada'};
await rpc('decide_membership_request',member.token,decision,false);
await rpc('decide_membership_request',admin.token,decision);
assert.deepEqual(await rows('families?select=id',member.token),[home]);
assert.equal((await rpc('household_directory',admin.token,{p_family_id:home.id})).length,2);
const shared=await rpc('family_code',admin.token,{p_family_id:home.id});
assert.match(shared,/^[0-9A-F]{16}$/);
await rpc('family_code',member.token,{p_family_id:home.id},false);
const outsider=await account('solicitante');
await rpc('request_household_access',outsider.token,{p_token:shared});
await request('/rest/v1/chat_messages',member.token,{family_id:home.id,body:'Hola desde pruebas'});
assert.equal((await rows('chat_messages?select=body',admin.token))[0].body,'Hola desde pruebas');
assert.deepEqual(await rows('chat_messages?select=id',outsider.token),[]);
await request('/rest/v1/chat_messages',outsider.token,{family_id:home.id,body:'Sin acceso'},false);
const alerts=await rows('notifications?select=kind,sender_id',admin.token);
assert.ok(alerts.some(a=>a.kind==='mensaje' && a.sender_id===member.id));
assert.ok(alerts.some(a=>a.kind==='solicitud' && a.sender_id===outsider.id));
const [profile]=await rpc('visible_avatars',admin.token,{p_ids:[member.id]});
assert.equal(profile.avatar,'12001');
await request('/rest/v1/personal_transactions',member.token,
  {operation_id:randomUUID(),concept:'Compra ficticia',kind:'gasto',amount_cop:30000});
assert.deepEqual(await rows('personal_transactions?select=id',admin.token),[]);
await rpc('set_household_member_role',admin.token,
  {p_family_id:home.id,p_user_id:member.id,p_new_role:null});
assert.deepEqual(await rows('families?select=id',member.token),[]);
assert.equal((await rows('personal_transactions?select=id',member.token)).length,1);
assert.deepEqual(await rows('chat_messages?select=id',member.token),[]);
console.log('Auth y PostgREST locales verificaron solicitud, aprobación, revocación y bolsillo.');
