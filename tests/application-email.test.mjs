import test from 'node:test';
import assert from 'node:assert/strict';
import {createHmac,randomUUID} from 'node:crypto';
import {deliver,runMail,runStandaloneMail,formatNotice} from '../deployment/application-email/mail.mjs';

const config={hostname:'smtp.example.test',port:465,user:'test',password:'fake',from:'notify@example.test'};
const item={status:'sending',job:randomUUID(),token:randomUUID(),to:'viewer@example.test',kind:'assigned',audience:'staff',
 organizationId:randomUUID(),groupId:randomUUID(),submissionId:randomUUID(),body:'Private message'};
function server({tls=true,login=false,auth='235 OK',final='250 OK',rcpt='250 OK'}={}){
 const sent=[];
 function connect(address,options){
  function make(encrypted){
   let sink;
   function reply(line){
    if(!line){sink.close();return;}
    for(const part of [line.slice(0,2),line.slice(2)+'\r\n'])sink.enqueue(new TextEncoder().encode(part));
   }
   const readable=new ReadableStream({start(c){sink=c;}});
   const writable=new WritableStream({write(data){
    const cmd=new TextDecoder().decode(data).slice(0,-2);
    sent.push(cmd);
    if(cmd.startsWith('EHLO'))return reply('250-example.test\r\n'+(!encrypted&&tls?'250-STARTTLS\r\n':'')+'250 AUTH '+(login?'LOGIN':'PLAIN LOGIN'));
    if(cmd==='STARTTLS')return reply('220 Ready');
    assert.ok(encrypted);
    if(cmd==='AUTH LOGIN'||cmd===btoa(config.user))return reply('334 go');
    if(cmd.startsWith('AUTH PLAIN ')||cmd===btoa(config.password))return reply(auth);
    if(cmd.startsWith('MAIL FROM:'))return reply('250 OK');
    if(cmd.startsWith('RCPT TO:'))return reply(rcpt);
    if(cmd==='DATA')return reply('354 Continue');
    if(cmd.startsWith('From:'))return reply(final);
    throw Error('Unexpected command');
   }});
   if(!encrypted||options.secureTransport==='on')reply('220 ready');
   return {opened:Promise.resolve(),readable,writable,startTls:()=>make(true),async close(){}};
  }
  return make(options.secureTransport==='on');
 }
 return {connect,sent};
}
test('TLS, STARTTLS and login deliver only the intended role link',async()=>{
 for(const port of [465,587]){
  const smtp=server({login:port===587});
  assert.equal(await deliver({...config,port},item,smtp.connect),'accepted');
  assert.equal(smtp.sent.includes('STARTTLS'),port===587);
  const text=Buffer.from(smtp.sent.at(-1).split('\r\n\r\n')[1],'base64').toString();
  assert.ok(text.includes('/app/o/'+item.organizationId+'/received/'+item.groupId+'/'+item.submissionId));
  assert.ok(!text.includes(item.body));
 }
 const reminder=formatNotice({...item,kind:'appointment_reminder',deadline:'2027-01-03T01:30:00Z'},config.from);
 const body=Buffer.from(reminder.split('\r\n\r\n')[1],'base64').toString();
 assert.ok(body.includes('9:30')&&body.includes('Manila time')&&!body.includes(item.body));
 const citizen=formatNotice({...item,audience:'applicant',kind:'received'},config.from);
 assert.ok(Buffer.from(citizen.split('\r\n\r\n')[1],'base64').toString().includes('/app/data-submissions/'+item.submissionId));
 assert.equal(formatNotice({...item,to:'x@example.test\r\nBcc: y@example.test'},config.from),undefined);
});
test('staff names stay in the body and never include employee IDs, email or private notes',()=>{
 for(const audience of ['applicant','staff']){
  const name=audience==='staff'?'Mika Reyes':'Permit Desk';
  const staff={relation:audience==='staff'?'covering':'from',person:{kind:'staff',name,mine:true,
   details:{position:'Licensing officer',department:'Permits',employeeId:'EMP-17',email:'mika@example.test'}}};
  const [headers,data]=formatNotice({...item,audience,kind:'message',staff,applicant:'Kai Santos · 1234567890'},config.from).split('\r\n\r\n');
  const body=Buffer.from(data,'base64').toString();
  assert.ok(!headers.includes(name));
  assert.ok(!headers.includes('Kai Santos'));
  assert.equal(body.includes('Applicant · Kai Santos · 1234567890'),audience==='staff');
  assert.ok(body.includes(audience==='staff'?'Covering this stage Mika Reyes (you)':'From Permit Desk'));
  assert.ok(body.includes('Licensing officer · Permits'));
  assert.ok(body.includes(audience==='staff'?'/app/o/'+item.organizationId+'/action-center':'/app/action-center'));
  assert.equal(body.includes('(you)'),audience==='staff');
  assert.doesNotMatch(body,/EMP-17|mika@example|Private message/);
 }
});
test('never downgrade, retry only known temporary failures, isolate ambiguous delivery',async()=>{
 const plain=server({tls:false});
 assert.equal(await deliver({...config,port:587},item,plain.connect),'failed');
 assert.deepEqual(plain.sent,['EHLO talaworks.ceintelly.com']);
 assert.equal(await deliver({...config,port:587},null,server({tls:false}).connect),'starttls_unavailable');
 assert.equal(await deliver(config,null,server({auth:'535 Authentication failed'}).connect),'auth_535');
 for(const [options,status] of [[{final:''},'uncertain'],[{final:'451 Temporary'},'retry'],[{rcpt:'550 Invalid'},'failed']]){
  assert.equal(await deliver(config,item,server(options).connect),status);
 }
});
test('scheduler requires configuration and verifies the connection before claiming mail',async()=>{
 const env={FRONTEND_ORIGIN:'https://talaworks.ceintelly.com',SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_OWNER_FILE_PROOF:'ab'.repeat(32)};
 for(const name of ['API','PUBLIC_API','DATA_PROCESSING','DATA_INTAKE'])env['TALAWORKS_WORKER_'+name+'_REVIEWED']='true';
 const smtp=server(),calls=[];
 const http=async(url,request)=>{
  const {p_body,p_mac}=JSON.parse(request.body);
  assert.equal(p_mac,createHmac('sha256',Buffer.from(env.TALAWORKS_OWNER_FILE_PROOF,'hex')).update('talaworks-mail-v1\n'+p_body).digest('hex'));
  assert.ok(!p_body.includes(item.to));
  const cmd=JSON.parse(p_body);
  calls.push(cmd.action);
  if(cmd.action==='finish')assert.equal(cmd.result,'accepted');
  return Response.json([{status:'verify'},{status:'ready'},{status:'scanned'},item,{status:'recorded'},{status:'idle'}][calls.length-1]);
 };
 await runMail(env,smtp.connect,http);
 assert.equal(calls.length,0);
 Object.assign(env,{SMTP_HOST:config.hostname,SMTP_PORT:'465',SMTP_USER:config.user,SMTP_PASSWORD:config.password,SMTP_FROM:config.from});
 await runMail(env,smtp.connect,http);
 assert.deepEqual(calls,['scan','verified','scan','claim','finish','claim']);
 assert.equal(smtp.sent.filter(x=>x==='DATA').length,1);
});

test('standalone notices use the configured origin and record lost acceptance once',async()=>{
 const env={FRONTEND_ORIGIN:'https://docs.example.invalid',SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_OWNER_FILE_PROOF:'ab'.repeat(32),
  TALAWORKS_MAIL_DISPATCH_ENABLED:'true',TALAWORKS_MAIL_DISPATCH_REVIEWED:'true',
  SMTP_HOST:config.hostname,SMTP_PORT:'465',SMTP_USER:config.user,SMTP_PASSWORD:config.password,SMTP_FROM:config.from};
 const smtp=server({final:''}),calls=[];
 await assert.rejects(runStandaloneMail(env,smtp.connect,async(_url,init)=>{
  const command=JSON.parse(JSON.parse(init.body).p_body);
  calls.push(command.action);
  if(command.action==='finish')assert.equal(command.result,'uncertain');
  return Response.json([{status:'scanned'},item,{status:'recorded'}][calls.length-1]);
 }),/uncertain/);
 assert.deepEqual(calls,['scan','claim','finish']);
 const body=Buffer.from(smtp.sent.at(-1).split('\r\n\r\n')[1],'base64').toString();
 assert.ok(body.includes(env.FRONTEND_ORIGIN+'/app/o/'+item.organizationId));
 assert.ok(!body.includes('talaworks.ceintelly.com'));
 assert.equal(smtp.sent.filter(v=>v==='DATA').length,1);
});
