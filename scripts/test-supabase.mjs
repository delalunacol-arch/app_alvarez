import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';

// Ejecutar solo en la instancia local desechable del flujo de integración.
const cli = process.platform === 'win32' ? 'npx.cmd' : 'npx';
const settings = JSON.parse(execFileSync(cli, ['--yes','supabase@3.8.0','status','-o','json'],
  {encoding:'utf8',shell:process.platform==='win32'}));
const root = 'http://127.0.0.1:54321';
assert.equal(settings.API_URL, root);
const publicKey = settings.PUBLISHABLE_KEY || settings.ANON_KEY;
assert.ok(publicKey);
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
    assert.ok([400,401,403,409].includes(result.status),path+' debía ser denegada');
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
  const session=await request('/auth/v1/signup',null,{email,password,data:{display_name:name}});
  assert.ok(session.access_token,'Usar Auth local con confirmación automática');
  return {email,token:session.access_token,id:session.user.id};
}
const admin=await account('admin-a');
const member=await account('miembro-a');
const home={id:await rpc('create_family_with_admin',admin.token,{p_name:'Casa de prueba'})};
assert.equal((await rows('profiles?select=display_name',admin.token))[0].display_name,'admin-a');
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
const [cash]=await rows('personal_accounts?select=id',member.token);
assert.ok(cash?.id);
assert.deepEqual(await rows('personal_accounts?select=id&id=eq.'+cash.id,admin.token),[]);
await request('/rest/v1/personal_transactions',admin.token,
  {operation_id:randomUUID(),concept:'Compra ajena',kind:'gasto',amount_cop:30000,account_id:cash.id},false);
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
// Exercise Storage, financial RPCs and alarm delivery against the local Auth users.
const operation=randomUUID();
const receiptPath=home.id+'/'+member.id+'/'+operation+'.jpg';
const upload=await fetch(root+'/storage/v1/object/raices-evidence/'+receiptPath,{method:'POST',
 headers:{apikey:publicKey,Authorization:'Bearer '+member.token,'Content-Type':'image/jpeg'},body:Buffer.from('/9j/4AAQSkZJRgABAQAAAQABAAD/2Q==','base64')});
assert.ok(upload.ok,'El integrante puede subir el comprobante a su propia ruta');
const params={p_id:operation,p_family:home.id,p_kind:'aporte',p_amount:40000,p_category:'Otros',p_concept:'Aporte ficticio',p_evidence:'factura_oficial',p_note:'',p_pocket:true};
await rpc('record_operation',member.token,params);
await rpc('record_operation',member.token,params);
assert.equal((await rows('household_movements?select=amount',admin.token))[0].amount,40000);
assert.deepEqual(await rows('receipts?select=id',outsider.token),[]);
await request('/rest/v1/family_alarms',member.token,{family_id:home.id,target_scope:'usuario',target_user_id:admin.id,title:'Prueba',message:'Alarma local',urgency:'importante'});
const [alarm]=await rows('family_alarms?select=id,status',admin.token);
assert.equal(alarm.status,'activa');
assert.deepEqual(await rows('family_alarms?select=id',outsider.token),[]);
await rpc('answer_alarm',admin.token,{p_id:alarm.id,p_reply:'Voy en camino'});
assert.equal((await rows('family_alarms?select=status',member.token))[0].status,'atendida');
await request('/rest/v1/activities',member.token,{family_id:home.id,title:'Mercado local',kind:'compra'});
const [item]=await rows('activities?select=id,kind',admin.token);
await rpc('pick_item',member.token,{p_id:item.id,p_picked:true});
assert.equal((await rows('activities?select=picked',admin.token))[0].picked,true);
await request('/rest/v1/family_plans',admin.token,{family_id:home.id,period:'2026-12-01',category:'Mercado',limit_cop:90000,saved:0});
await request('/rest/v1/family_plans',member.token,{family_id:home.id,period:'2026-12-01',category:'Otros',limit_cop:90000,saved:0},false);
const [movement]=await rows('household_movements?select=id,version,day',member.token);
await rpc('correct_operation',admin.token,{p_id:movement.id,p_version:movement.version,p_amount:40000,p_concept:'Aporte revisado',p_void:false,p_reason:'Concepto de prueba'});
assert.equal((await rows('finance_audit?select=reason',admin.token))[0].reason,'Concepto de prueba');
assert.deepEqual(await rows('finance_audit?select=id',member.token),[]);
const month=movement.day.slice(0,7)+'-01';
const revision=await rpc('report_revision',admin.token,{p_family:home.id,p_month:month});
await rpc('confirm_day_archive',admin.token,{p_family:home.id,p_day:movement.day,p_revision:revision,p_format:'PDF',p_images:1});
assert.equal(await rpc('month_backed_up',member.token,{p_family:home.id,p_month:month}),false);
await rpc('confirm_archive',admin.token,{p_family:home.id,p_month:month,p_revision:revision,p_format:'PDF',p_images:1});
assert.equal(await rpc('month_backed_up',member.token,{p_family:home.id,p_month:month}),true);
await rpc('set_household_member_role',admin.token,{p_family_id:home.id,p_user_id:member.id,p_new_role:'familiar_secundario'});
assert.deepEqual(await rows('household_movements?select=id',member.token),[]);
assert.deepEqual(await rows('family_plans?select=id',member.token),[]);
// El invitado puede organizar y financiar eventos, nunca propósitos internos.
await request('/rest/v1/activities',member.token,{family_id:home.id,kind:'evento',title:'Festival',description:'Apoyo',target:10000});
const [event]=await rows('activities?select=id&kind=eq.evento',admin.token);
await request('/rest/v1/event_reactions',admin.token,{event_id:event.id,reaction:'support'});
assert.equal((await rows('event_reactions?select=reaction',member.token))[0].reaction,'support');
await request('/rest/v1/personal_accounts',admin.token,{name:'Pruebas',kind:'Banco',opening:35000});
const [bank]=await rows('personal_accounts?select=id&name=eq.Pruebas',admin.token);
const input={p_id:randomUUID(),p_event:event.id,p_account:bank.id,p_amount:10000};
assert.equal(await rpc('contribute_to_event',admin.token,input),true);
assert.equal(await rpc('contribute_to_event',admin.token,input),true);
assert.ok((await rows('notifications?select=message&kind=eq.evento',member.token)).some(x=>x.message?.endsWith('te aportó COP 10.000 en Festival')));
await request('/rest/v1/household_purposes',admin.token,{family_id:home.id,title:'Viaje',target_date:'2027-12-31',budget_cop:20000});
const [purpose]=await rows('household_purposes?select=id',admin.token);
assert.deepEqual(await rows('household_purposes?select=id',member.token),[]);
assert.equal(await rpc('contribute_to_purpose',admin.token,{p_id:randomUUID(),p_purpose:purpose.id,p_account:bank.id,p_amount:20000}),true);
assert.equal((await rows('personal_transactions?select=id',admin.token)).length,2);
await rpc('set_household_member_role',admin.token,
  {p_family_id:home.id,p_user_id:member.id,p_new_role:null});
assert.deepEqual(await rows('families?select=id',member.token),[]);
assert.equal((await rows('personal_transactions?select=id',member.token)).length,2);
assert.deepEqual(await rows('chat_messages?select=id',member.token),[]);
await rpc('seed_local_wallet',member.token,{});
await rpc('seed_local_wallet',member.token,{});
assert.equal((await rows('personal_transactions?select=id',member.token)).length,4);
assert.equal(await rpc('my_streak',member.token,{}),1);
console.log('Auth y PostgREST locales verificaron solicitud, aprobación, revocación y bolsillo.');
