import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {base,partnerFixture,keypair} from './partner-fixture.ts';
import {project,type View} from '../src/bridge/applications.ts';
import {deliverNext,receiveEvent} from '../src/bridge/events.ts';
import {decodeJwt} from 'jose';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {partnerListener,postgres} from '../src/bridge/node.ts';

const scope={organizationId:id(),groupId:id()},app=id();
const view:View={...scope,submissionId:app,ruleVersion:2,revision:6,screen:'review',audience:'applicant',
  steps:[],receiptId:id(),state:'received',decision:null,corrections:0,actions:[],messages:[]};
const read=async()=>({open:async()=>view,prepare:()=>assert.fail(),download:async()=>assert.fail()});
const f=await partnerFixture(read);
test.after(()=>f.db.close());
const {call,register,access,db,state,seconds}=f;
const {admin}=access;
const session=()=>({signal:new AbortController().signal});
const setup=async(names=['read'],granted=names)=>{
  const p=await register(scope,'applicant',names);
  const principal=id(),sub=id(),link=await p.link(sub,principal);
  const grant=await p.grant(link,granted);
  return {...p,sub,linkId:link,principal,grantId:grant};
};

test('contract has only the five versioned resources and one unauthenticated exchange',async()=>{
  const api=JSON.parse(await readFile(new URL('../docs/talabridge-v1.openapi.json',import.meta.url),'utf8'));
  assert.equal(api.servers[0].url,'/bridge/v1');
  assert.equal(Object.keys(api.paths).length,5);
  assert.deepEqual(api.security,[{delegation:[]}]);
  for(const [path,ops] of Object.entries(api.paths)){
    if(path!=='/exchange')assert.ok(Object.values(ops as object).every(op=>!('security' in op)));
  }
  assert.equal((await call('/session')).status,401);
  assert.equal((await call('/exchange','POST',{value:'x'.repeat(70000)})).status,413);
  state.admit=false;
  assert.equal((await call('/exchange','POST',{})).status,429);
  state.admit=true;
});

test('registration rejects cross-role grants, private keys, insecure destinations and extra fields',async()=>{
  const {c,linkId}=await setup();
  for(const patch of [{role:'owner'},{permissions:['read','handover']},{tenant:''},{issuer:'http://test.invalid/'},
    {credentials:'test'},{clientKey:{...c.clientKey,d:'secret'}},{issuerKey:c.clientKey},
    {redirectUri:'https://user@demo.invalid/'},{audience:base+'/other'},{webhook:'http://events.invalid/'}])
    await assert.rejects(admin.register({...c,integrationId:id(),...patch} as typeof c));
  await assert.rejects(admin.grant(c.integrationId,linkId,['read','submit'],state.time+60000));
});

test('signed client and issuer proofs are not interchangeable or transferable',async()=>{
  const p=await setup(),sub=p.sub;
  const reject=async(input:unknown)=>{
    const res=await call('/exchange','POST',input);
    assert.equal(res.status,401);
    assert.deepEqual(await res.json(),{error:'unauthenticated'});
  };
  for(const patch of [{iss:'https://elsewhere.invalid/'},{tenant:'other'},{sub:'same-email'},{aud:[base,'other']},
    {aud:'api'},{redirectUri:p.c.redirectUri+'/'},{role:'staff'},{groupId:id()},{integrationId:id()},
    {organizationId:id()},{iat:seconds()+1},{exp:seconds()+61},{exp:seconds()}])await reject(await p.exchange(sub,patch));
  for(const patch of [{iss:'client'},{sub:id()},{aud:base},{nonce:id()},{iat:seconds()+2},{exp:seconds()}])
    await reject(await p.exchange(sub,{},patch));
  const normal=await p.exchange(sub),bad=await keypair();
  await reject({...normal,redirectUri:p.c.redirectUri+'?redirect=away'});
  for(const [type,key] of [['talabridge-link+jwt',p.identity.privateKey],['talabridge-handoff+jwt',bad.privateKey]] as const){
    const proof=await p.proof(sub,{},type,key);
    await reject({...normal,handoff:proof.handoff,clientAssertion:await p.assertion(proof.nonce)});
  }
  const proof=await p.proof(sub);
  await reject({...normal,handoff:proof.handoff,clientAssertion:await p.assertion(proof.nonce,{},bad.privateKey)});
  assert.equal((await call('/exchange','POST',{...normal,principalId:id()})).status,400);
});

test('fresh native proof and explicit consent bind issuer, tenant and subject independently of email',async()=>{
  const a=await setup(),b=await register(scope,'applicant',['read'],'https://other.invalid/login');
  const external=id();
  state.authAge=60001;
  await assert.rejects(b.link(a.sub,external));
  state.authAge=0;state.consent=false;
  await assert.rejects(b.link(a.sub,external));
  state.consent=true;
  await b.grant(await b.link(a.sub,external));
  await b.grant(await b.link('alternative',a.principal));
  const who=async(sub:string)=>(await access.resolve((await access.exchange(await b.exchange(sub))).accessToken)).principalId;
  assert.equal(await who(a.sub),external);
  assert.equal(await who('alternative'),a.principal);
  await assert.rejects(b.link(a.sub,a.principal));
  await assert.rejects(b.grant(a.linkId));
  await assert.rejects(admin.link(b.c.integrationId,external,(await b.proof('other',{principalId:id()},'talabridge-link+jwt')).handoff));
  state.consent=false;
  await assert.rejects(admin.unlink(a.linkId));
  state.consent=true;
  const session=await access.exchange(await a.exchange(a.sub));
  await admin.unlink(a.linkId);
  await assert.rejects(access.resolve(session.accessToken));
  await assert.rejects(a.connect(a.sub));
});

test('racing exchanges consume the assertion and handoff once, expiry and logout are enforced',async()=>{
  const p=await setup(),jti=id(),first=await p.exchange(p.sub,{},{jti});
  const pair=await Promise.all([call('/exchange','POST',first),call('/exchange','POST',first)]);
  assert.deepEqual(pair.map(x=>x.status).sort(),[200,401]);
  const token=(await pair.find(x=>x.ok)!.json()).accessToken;
  assert.equal((await call('/exchange','POST',await p.exchange(p.sub,{},{jti}))).status,401);
  const fresh=await p.connect(p.sub);
  await assert.rejects(fresh.request('//evil.invalid/',session()));
  await assert.rejects(fresh.request('/applications/'+app+'/results/..',session()));
  await fresh.close();
  await assert.rejects(fresh.request('/session',session()));
  assert.equal((await call('/session','GET',undefined,token)).status,200);
  state.time+=300000;
  assert.equal((await call('/session','GET',undefined,token)).status,401);
  await admin.prune();
});

test('narrow grant hides private fields, non-public messages, documents and actions',async()=>{
  const p=await setup(['read','messages','submit','results'],['read']);
  const token=(await access.exchange(await p.exchange(p.sub))).accessToken;
  const d=await access.resolve(token);
  const sample={...view,privateNote:'PRIVATE',messages:[{kind:'note',text:'PRIVATE',id:id(),time:''}],
    actions:['submit','approve'],release:{releaseId:id(),acknowledgedAt:null,documents:[
      {attachmentId:id(),slotId:id(),label:'PRIVATE',available:false,mime:'text/plain',bytes:20}]}};
  const result=project(d,app,sample);
  assert.ok(!JSON.stringify(result).includes('PRIVATE'));
  assert.deepEqual(result.view.actions,[]);
  assert.throws(()=>project(d,app,{...view,groupId:id()}));
  assert.throws(()=>project(d,id(),view));
  assert.throws(()=>project(d,app,{...view,audience:'staff'}));
  await admin.revokeGrant(p.grantId);
  await assert.rejects(access.resolve(token));
  await assert.rejects(p.connect(p.sub));
  await p.grant(p.linkId,['read'],state.time+2000);
  const short=await p.connect(p.sub);
  state.time+=2001;
  assert.equal((await short.request('/session',session())).status,401);
});

test('webhook leases retry, verify, deduplicate, reject forgeries and discard stale or revoked work',async()=>{
  const p=await setup(['read','submit','events']),keys=await keypair();
  const add=async()=>db.query(`INSERT INTO talabridge.events(id,grant_id,application,action,revision,created_at,next_at)
    VALUES($1,$2,$3,'submit',6,$4,$4)`,[id(),p.grantId,app,state.time]);
  const deliveries:string[]=[];
  let available=false,refresh=0;
  const send=async(req:Request)=>{
    assert.equal(req.redirect,'manual');
    assert.equal(req.url,p.c.webhook);
    deliveries.push(await req.text());
    return new Response(null,{status:available?204:503});
  };
  const deliver=()=>deliverNext({db,access,resolve:read,signingKey:keys.privateKey,send});
  const receive=(token:string,key=keys.publicKey)=>receiveEvent(db,token,{base,webhook:p.c.webhook!,
    key,integrationId:p.c.integrationId,now:f.now,enqueue:async(_tx,ref)=>{assert.equal(ref,app);refresh++;}});
  await add();
  assert.equal(await deliver(),'queued');
  assert.equal(await deliver(),'idle');
  await add();
  available=true;
  assert.equal(await deliver(),'sent');
  state.time+=3000;
  assert.equal(await deliver(),'sent');
  assert.equal(decodeJwt(deliveries[0]).jti,decodeJwt(deliveries[2]).jti);
  const second=deliveries[1];
  assert.deepEqual(Object.keys(decodeJwt(second)).sort(),
    ['action','application','aud','exp','iat','integrationId','iss','jti','revision','sequence','version']);
  await assert.rejects(receive(second,(await keypair()).publicKey));
  await assert.rejects(receive(second.slice(0,-12)+'not-a-signature'));
  assert.equal(await receive(second),'queued');
  assert.equal(await receive(second),'ignored');
  assert.equal(await receive(deliveries[2]),'ignored');
  assert.equal(refresh,1);
  state.time+=61000;
  await assert.rejects(receive(second));
  await add();
  available=false;
  for(let i=0;i<5;i++){
    assert.equal(await deliver(),i===4?'failed':'queued');
    state.time+=40000;
  }
  await add();assert.equal(await deliver(),'queued');
  await admin.revokeClient(p.c.integrationId);
  state.time+=3000;
  const count=deliveries.length;
  assert.equal(await deliver(),'denied');
  assert.equal(deliveries.length,count);
  await assert.rejects(p.connect(p.sub));
});

test('local HTTP exchange, group profile, scoped read, logout and failed token reuse',async t=>{
  const server=createServer(partnerListener(base,f.api));
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>{server.close();server.closeAllConnections();});
  const address=server.address();
  assert.ok(address&&typeof address==='object');
  const url='http://127.0.0.1:'+address.port+'/bridge/v1';
  const p=await setup();
  const exchange=await fetch(url+'/exchange',{method:'POST',headers:{'content-type':'application/json'},
    body:JSON.stringify(await p.exchange(p.sub))});
  assert.equal(exchange.status,200);
  const headers={authorization:'Bearer '+(await exchange.json()).accessToken};
  const profile=await fetch(url+'/session',{headers});
  assert.deepEqual(await profile.json(),{...scope,version:1,audience:'applicant',permissions:['read']});
  const result=await fetch(url+'/applications/'+app,{headers});
  assert.equal((await result.json()).view.receiptId,view.receiptId);
  assert.equal((await fetch(url+'/session',{method:'DELETE',headers})).status,204);
  assert.equal((await fetch(url+'/session',{headers})).status,401);
});

test('pool adapter commits and rolls back on the same checked-out connection',async()=>{
  const trace:string[]=[];
  const pool=postgres({query:async()=>assert.fail(),connect:async()=>({
    query:async sql=>{trace.push(sql);return {rows:[]};},release:destroy=>{trace.push(destroy?'discard':'release');}
  })});
  await pool.transaction(async tx=>{await tx.query('step');});
  await assert.rejects(pool.transaction(async()=>{throw new Error('interrupted');}));
  assert.deepEqual(trace,['BEGIN','step','COMMIT','release','BEGIN','ROLLBACK','release']);
});

test('a grant revoked during native event authorization stops delivery',async()=>{
  const p=await setup(['read','submit','events']);
  await db.query(`INSERT INTO talabridge.events(id,grant_id,application,action,revision,created_at,next_at)
    VALUES($1,$2,$3,'submit',6,$4,$4)`,[id(),p.grantId,app,state.time]);
  const keys=await keypair();
  let attempts=0;
  const outcome=await deliverNext({db,access,signingKey:keys.privateKey,
    resolve:async()=>{await admin.revokeGrant(p.grantId);return read();},
    send:async()=>{attempts++;return new Response();}});
  assert.equal(outcome,'denied');
  assert.equal(attempts,0);
});

test('an isolated consumed handoff or client assertion cannot be reused with a new counterpart',async()=>{
  const p=await setup(),first=await p.proof(p.sub);
  const clientAssertion=await p.assertion(first.nonce);
  const payload={integrationId:p.c.integrationId,redirectUri:p.c.redirectUri,clientAssertion,handoff:first.handoff};
  assert.equal((await call('/exchange','POST',payload)).status,200);
  assert.equal((await call('/exchange','POST',{...payload,clientAssertion:await p.assertion(first.nonce)})).status,401);
  const next=await p.proof(p.sub);
  assert.equal((await call('/exchange','POST',{...payload,handoff:next.handoff})).status,401);
  assert.equal((await call('/exchange','POST',{...payload,handoff:next.handoff,clientAssertion:await p.assertion(next.nonce)})).status,200);
});
