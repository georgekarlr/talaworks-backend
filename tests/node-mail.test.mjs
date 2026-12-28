import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:net';
import {createSecureContext,TLSSocket} from 'node:tls';
import {once} from 'node:events';
import {execFileSync} from 'node:child_process';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {randomUUID} from 'node:crypto';
import {dispatchMail,nodeMailConnect} from '../src/ops/node-mail.mjs';
import {deliver} from '../deployment/application-email/mail.mjs';

test('Node authenticates over implicit TLS and STARTTLS and refuses an untrusted certificate',async t=>{
 const root=await mkdtemp(join(tmpdir(),'tw-smtp-'));
 t.after(()=>rm(root,{recursive:true,force:true}));
 const key=join(root,'key.pem'),cert=join(root,'cert.pem');
 execFileSync('openssl',['req','-x509','-newkey','rsa:2048','-nodes','-days','1','-subj','/CN=localhost',
   '-addext','subjectAltName=DNS:localhost','-keyout',key,'-out',cert],{stdio:'ignore'});
 const ca=await readFile(cert),secureContext=createSecureContext({key:await readFile(key),cert:ca});
 for(const port of [465,587]){
  let authenticated=0,unexpected=false;
  function speak(s,encrypted,greeting){
   s.on('error',()=>{});
   if(greeting)s.write('220 local\r\n');
   let buf='';
   function onData(chunk){
    buf+=chunk.toString();
    if(!buf.endsWith('\r\n'))return;
    const cmd=buf.slice(0,-2);buf='';
    if(cmd.startsWith('EHLO '))s.write(encrypted?'250 AUTH PLAIN\r\n':'250 STARTTLS\r\n');
    else if(!encrypted&&cmd==='STARTTLS'){
     s.off('data',onData);s.write('220 upgrade\r\n');speak(new TLSSocket(s,{isServer:true,secureContext}),true,false);
    }else if(encrypted&&cmd.startsWith('AUTH PLAIN ')){authenticated++;s.write('235 verified\r\n');}
    else{unexpected=true;s.destroy();}
   }
   s.on('data',onData);
  }
  const server=createServer(s=>port===465?speak(new TLSSocket(s,{isServer:true,secureContext}),true,true):speak(s,false,true));
  server.listen(0,'127.0.0.1');await once(server,'listening');
  try{
   const config={hostname:'localhost',port,user:'fixture',password:randomUUID(),from:'bot@example.invalid'};
   const connect=trust=>(addr,opts)=>nodeMailConnect({...addr,port:server.address().port},opts,trust);
   assert.equal(await deliver(config,null,connect(ca),4000),'verified');
   assert.notEqual(await deliver(config,null,connect(),4000),'verified');
   assert.equal(authenticated,1);
   assert.equal(unexpected,false);
  }finally{server.close()}
 }
});
test('standalone scheduler fails closed and emits only aggregate alerts',async()=>{
 const rows=[],never=()=>{throw Error('unexpected connection')};
 const env={TALAWORKS_MAIL_DISPATCH_ENABLED:'true',FRONTEND_ORIGIN:'https://app.example.invalid',
  SMTP_HOST:'mail.example.invalid',SMTP_PORT:'465',SMTP_USER:'sender',SMTP_PASSWORD:randomUUID(),SMTP_FROM:'bot@example.invalid',
  SUPABASE_URL:'https://test.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',TALAWORKS_OWNER_FILE_PROOF:'ab'.repeat(32)};
 const run=(settings,transport)=>dispatchMail(settings,never,transport,row=>rows.push(row));
 await run({},never);assert.deepEqual(rows,[]);
 await assert.rejects(run(env,never));
 env.TALAWORKS_MAIL_DISPATCH_REVIEWED='true';
 const commands=[];
 await run(env,async(url,init)=>{
  const cmd=JSON.parse(JSON.parse(init.body).p_body);
  commands.push(cmd.action);
  return Response.json({status:cmd.action==='scan'?'scanned':'idle'});
 });
 assert.deepEqual(commands,['scan','claim']);
 await assert.rejects(run(env,async()=>{throw Error(env.SMTP_PASSWORD)}));
 assert.deepEqual(rows.map(r=>r.alerts),[['dispatch_failure'],[],['dispatch_failure']]);
 assert.ok(!JSON.stringify(rows).includes(env.SMTP_PASSWORD));
});
