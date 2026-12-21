// CI-only concurrency fixture: actual application, distinct actor/submission/
// reservation/object scopes, fixed synthetic Auth and B2 provider responses.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {generateKeyPair,exportJWK,SignJWT} from 'jose';
import {resolve} from 'node:path';
import {request as httpRequest} from 'node:http';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {createRequire} from 'node:module';
import {startWorkerdSample} from './workerd-process-sample.mjs';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json');
const {Miniflare}=require('miniflare');
async function exerciseUploads(distributed=false,cancellation=false,errorParity=false){
const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const origin='https://example.supabase.co',subject=uid(1),machineSession=uid(2),destinationId=uid(3),slotId=uid(4),size=distributed?41:10*1024*1024,mime='text/plain';
const store={destinationId,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'fixture-transfer-key',applicationKey:'synthetic-transfer-secret-123'};
const fingerprint=createHash('sha256').update(JSON.stringify(['b2-native-v4-managed',destinationId,store.accountId,store.bucketId,store.prefix+destinationId+'/'])).digest('hex');
const manifest=[{destinationId,mode:'talaworks_managed',fingerprint}];
const cfg={review:{enabled:true,reviewed:true,fileLifecycle:true},machine:{reviewed:true,issuanceReviewed:true,url:origin,publishableKey:'sb_publishable_fixture',purpose:'transfer',subject,email:'transfer@example.invalid',password:'x'.repeat(40)},managed:[store]};
const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
const {privateKey,publicKey}=await generateKeyPair('ES256'),jwk={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
const fixtures=Array.from({length:errorParity?4:3},(_,n)=>{
 const i=100+n*20,bytes=Buffer.alloc(size,65+n),sha256=createHash('sha256').update(bytes).digest('hex'),sha1=createHash('sha1').update(bytes).digest('hex');
 return {token:'fixture-upload-actor-'+n+'-000000000000',principal:uid(i),session:uid(i+1),submissionId:uid(i+2),reservationId:uid(i+3),attachmentId:uid(i+4),objectId:uid(i+5),attemptId:uid(i+6),key:uid(i+7),generation:'fixture-generation-'+n,bytes,sha256,sha1,expiresAt:Date.now()+300000,events:[],reserved:false,claimed:false,stored:false,recorded:false,committed:false};
});
for(const f of fixtures){f.name=store.prefix+destinationId+'/'+f.objectId;f.receipt={attachmentId:f.attachmentId,submissionId:f.submissionId,slotId,revision:2,bytes:size,mime};}
const tokens=new Set();let issued=0,held=0,release,hold=new Promise(r=>{release=r;});
const events=[],correlations=new Map(),proofChecks=[];
let disconnected=false;const classifications=[];
const expectedEvents=['tw_attachment_http_reserve','tw_attachment_http_claim','provider_upload','tw_attachment_http_record_stored','provider_readback','tw_attachment_http_commit_verified'];
const transferPath=f=>'/api/v1/data-submissions/'+f.submissionId+'/attachment-reservations/'+f.reservationId+'/transfer';
const downloadPath=f=>'/api/v1/data-submissions/'+f.submissionId+'/submitted-attachments/'+f.attachmentId+'/download';
const validLease=l=>l&&Object.keys(l).sort().join(',')==='expiresAt,fence,kind,leaseId,phase,principalId,sessionId'&&['read','write'].includes(l.kind)&&l.phase==='active'&&Number.isSafeInteger(l.fence)&&l.fence>0&&l.expiresAt===300100&&/^[0-9a-f-]{36}$/.test(l.leaseId);
const proofService=async req=>{
 try{
  const u=new URL(req.url),op=u.pathname.split('/').at(-1),auth=req.headers.get('authorization');
  assert.ok(distributed);assert.equal(u.origin,'https://settlement.fixture.invalid');assert.equal(req.method,'POST');assert.equal(auth,null);
  console.log('BRIDGE PROOF mock entered',op);
  const a=await req.json(),l=a.lease;
  assert.ok(validLease(l));
  const f=fixtures.find(f=>f.principal===l.principalId&&f.session===l.sessionId);assert.ok(f);
  if(op==='start'){
   const read=errorParity&&f===fixtures[3];
   assert.equal(l.kind,read?'read':'write');assert.equal(a.path,read?downloadPath(f):transferPath(f));assert.equal(a.method,read?'GET':'POST');assert.ok(f.reserved&&!f.claimed);
   assert.ok(!correlations.has(l.leaseId)&&![...correlations.values()].some(x=>x.f===f));
   correlations.set(l.leaseId,{lease:l,f,scope:{path:a.path,method:a.method},verified:false});return new Response(null,{status:204});
  }
  if(op==='classify'){
   assert.ok(errorParity);const c=correlations.get(l.leaseId);assert.ok(c);assert.deepEqual(c.lease,l);
   assert.deepEqual(a.scope,c.scope);
   const read=f===fixtures[3];
   assert.deepEqual(a.outcome,read?{status:403,error:'ATTACHMENT_READ_UNAVAILABLE'}:{status:409,error:'ATTACHMENT_TRANSFER_UNCONFIRMED'});
   assert.equal(c.classified,undefined);
   // The synthetic canonical claim rejected without effect; no provider
   // execution or mutation may have occurred for this exact reservation.
   const verified=(read?f.readRejected===true&&JSON.stringify(f.events)===JSON.stringify(['tw_attachment_http_reserve','tw_attachment_http_read_target']):f===fixtures[0]&&f.claimRejected===true&&JSON.stringify(f.events)===JSON.stringify(['tw_attachment_http_reserve','tw_attachment_http_claim']))&&!f.claimed&&!f.providerActive&&!f.stored&&!f.recorded&&!f.committed;
   c.classified=verified;classifications.push({f,verified});return Response.json({verified});
  }
  assert.equal(op,'verify');const c=correlations.get(l.leaseId);
  assert.ok(c);assert.deepEqual(c.lease,l);assert.equal(c.f,f);assert.equal(c.verified,false);
  const {phase,expiresAt,...ref}=l;assert.deepEqual(a.command,{type:'settled',...ref});
  // Independent mock provider and RPC records, NOT the HTTP app response.
  if(errorParity&&f===fixtures[3]){
   assert.equal(c.classified,true);assert.equal(f.readRejected,true);
   assert.deepEqual(f.events,['tw_attachment_http_reserve','tw_attachment_http_read_target']);
   assert.ok(!f.claimed&&!f.providerActive&&!f.stored&&!f.recorded&&!f.committed);
   c.verified=true;proofChecks.push({f,verified:true});return Response.json({verified:true});
  }
  if(errorParity&&f===fixtures[0]){
   assert.equal(c.classified,true);assert.equal(f.claimRejected,true);
   assert.deepEqual(f.events,['tw_attachment_http_reserve','tw_attachment_http_claim']);
   assert.ok(!f.claimed&&!f.providerActive&&!f.stored&&!f.recorded&&!f.committed);
   c.verified=true;proofChecks.push({f,verified:true});return Response.json({verified:true});
  }
  assert.deepEqual(f.events,expectedEvents);assert.ok(f.stored&&f.recorded&&f.committed&&!f.providerActive);
  // A disconnected fixture client provides no trusted termination proof.
  // Even a complete synthetic commit must not be mistaken for such proof.
  const verified=f!==fixtures[2]&&!(cancellation&&disconnected&&f===fixtures[0]);c.verified=verified;proofChecks.push({f,verified});
  return Response.json({verified});
 }catch(e){console.error('BRIDGE PROOF mock assertion failed',e);return Response.json({verified:false},{status:503});}
};
const outboundService=async req=>{
 const u=new URL(req.url),op=u.pathname.split('/').at(-1),auth=req.headers.get('authorization');
 assert.notEqual(u.origin,'https://settlement.fixture.invalid','proof transport must use private binding');
 events.push(op);
 if(u.origin===origin){
  if(op==='user'||op==='tw_c2_session'){
   const f=fixtures.find(f=>auth==='Bearer '+f.token);assert.ok(f);
   return Response.json(op==='user'?{id:f.principal,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01',is_anonymous:false}:{principal:{principalId:f.principal},session:{principalId:f.principal,sessionId:f.session,authMethod:'native_tala'},identities:[{}]});
  }
  if(op==='token'){
   assert.equal(auth,null);assert.equal(u.search,'?grant_type=password');assert.deepEqual(await req.json(),{email:'transfer@example.invalid',password:'x'.repeat(40)});
   const now=Math.floor(Date.now()/1000),token=await new SignJWT({iss:origin+'/auth/v1',aud:'authenticated',role:'tw_attachment_http_transfer',sub:subject,session_id:machineSession,is_anonymous:false,iat:now,exp:now+240,jti:'fixture-'+(++issued)}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
   tokens.add('Bearer '+token);return Response.json({access_token:token,refresh_token:'fixture-refresh-'+issued,token_type:'bearer',user:{id:subject}});
  }
  if(op==='jwks.json'){assert.equal(auth,null);return Response.json({keys:[jwk]});}
  assert.ok(tokens.has(auth));const a=await req.json(),f=fixtures.find(f=>f.submissionId===a.p_submission);assert.ok(f);assert.deepEqual(a.p_manifest,manifest);
  f.events.push(op);
  if(op!=='tw_attachment_http_record_stored'){assert.equal(a.p_actor,f.principal);assert.equal(a.p_session,f.session);}
  if(op==='tw_attachment_http_reserve'){
   assert.ok(!f.reserved);assert.equal(a.p_bytes,size);assert.equal(a.p_sha256,f.sha256);assert.equal(a.p_key,f.key);f.reserved=true;
   return Response.json({reservationId:f.reservationId,submissionId:f.submissionId,slotId,expiresAt:f.expiresAt,bytes:size,mime});
  }
  if(op==='tw_attachment_http_read_target'){
   assert.ok(errorParity&&f===fixtures[3]);assert.equal(a.p_attachment,f.attachmentId);
   assert.ok(!f.claimed&&!f.stored);f.readRejected=true;
   return Response.json({code:'42501',message:'synthetic definitive read denial'},{status:403});
  }
  if(op==='tw_attachment_http_claim'){
   assert.ok(f.reserved&&!f.claimed);assert.equal(a.p_res,f.reservationId);
   if(errorParity&&f===fixtures[0]){f.claimRejected=true;return Response.json({code:'40001',message:'synthetic definitive claim rejection'},{status:409});}
   f.claimed=true;
   return Response.json({reservationId:f.reservationId,destinationId,objectId:f.objectId,attemptId:f.attemptId,draftRevision:1,expectedBytes:size,expectedSha256:f.sha256,expectedMime:mime,allowedMimeTypes:[mime],expiresAt:f.expiresAt});
  }
  if(op==='tw_attachment_http_record_stored'){
   assert.ok(f.stored&&!f.recorded);assert.equal(Object.hasOwn(a,'p_actor'),false);assert.equal(a.p_generation,f.generation);f.recorded=true;return Response.json(true);
  }
  assert.equal(op,'tw_attachment_http_commit_verified');assert.ok(f.recorded&&f.stored&&!f.committed);assert.equal(a.p_generation,f.generation);assert.equal(a.p_sha256,f.sha256);assert.equal(a.p_bytes,size);f.committed=true;return Response.json(f.receipt);
 }
 if(op==='b2_authorize_account'){
  assert.equal(auth,'Basic '+Buffer.from(store.keyId+':'+store.applicationKey).toString('base64'));
  return Response.json({accountId:store.accountId,authorizationToken:'transfer-provider-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:store.bucketId}],namePrefix:store.prefix+destinationId+'/',capabilities:['listFiles','readFiles','writeFiles','listBuckets']}}}});
 }
 if(op==='b2_list_buckets')return Response.json({buckets:[{bucketId:store.bucketId,bucketType:'allPrivate'}]});
 if(op==='b2_get_upload_url'){assert.equal(auth,'transfer-provider-token');return Response.json({bucketId:store.bucketId,authorizationToken:'fixture-upload-token',uploadUrl:'https://pod-fixture.backblaze.com/b2api/v4/b2_upload_file/'+store.bucketId+'/fixture'});}
 if(u.hostname==='pod-fixture.backblaze.com'){
  const f=fixtures.find(f=>f.name===decodeURIComponent(req.headers.get('x-bz-file-name')));assert.ok(f&&f.claimed&&!f.stored);assert.equal(auth,'fixture-upload-token');assert.equal(req.headers.get('x-bz-content-sha1'),f.sha1);
  const body=Buffer.from(await req.arrayBuffer());assert.equal(body.length,size);assert.equal(createHash('sha256').update(body).digest('hex'),f.sha256);
  f.events.push('provider_upload');f.providerActive=true;
  if(distributed)assert.ok([...correlations.values()].some(x=>x.f===f));
  try{if(hold){held++;await hold;}}finally{f.providerActive=false;}
  if(errorParity&&f===fixtures[2])return Response.json({error:'synthetic uncertain provider outcome'},{status:503});
  f.stored=true;return Response.json({bucketId:store.bucketId,fileName:f.name,contentLength:size,contentSha1:f.sha1,action:'upload',fileId:f.generation});
 }
 assert.equal(op,'b2_download_file_by_id');const f=fixtures.find(f=>f.generation===u.searchParams.get('fileId'));assert.ok(f&&f.stored&&f.recorded);assert.equal(auth,'transfer-provider-token');f.events.push('provider_readback');
 return new Response(f.bytes,{headers:{'X-Bz-File-Id':f.generation,'X-Bz-File-Name':f.name,'Content-Length':String(size)}});
};
const common={modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],outboundService};
const app={...common,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'integrated-storage-test.mjs'),bindings:{...flags,INTEGRATED_STORAGE_FIXTURE:JSON.stringify(cfg)},ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:'12362',simple:{limit:50,period:60}}}};
const dir=distributed?mkdtempSync(resolve(tmpdir(),'tw-bridge-admission-')):undefined;
const classes={ADMISSION:{className:'EdgeAdmissionFixture',useSQLite:true},JOURNAL:{className:'EdgeJournalFixture',useSQLite:true},EVIDENCE:{className:'EdgeEvidenceFixture',useSQLite:true}};
const runtime=distributed?new Miniflare({cf:false,host:'127.0.0.1',durableObjectsPersist:dir,workers:[
 {...common,name:'authority',scriptPath:resolve(process.env.WORKERS_TEST_DIR,'storage-admission-do-test.mjs'),bindings:{FIXTURE_ROLE:'authority',FIXTURE_PROVIDER_SETTLEMENT:'true',...(cancellation?{FIXTURE_LOOPBACK_CANCEL:'true'}:{})},durableObjects:classes,serviceBindings:{EDGE_A:'bridge-a',EDGE_B:'bridge-b',SETTLEMENT:proofService}},
 ...['bridge-a','bridge-b'].map((name,i)=>({...app,name,bindings:{...app.bindings,FIXTURE_PROVIDER_SETTLEMENT:'true',...(cancellation?{FIXTURE_LOOPBACK_CANCEL:'true'}:{}),...(errorParity?{FIXTURE_ERROR_PARITY:'true'}:{})},durableObjects:{ADMISSION:{...classes.ADMISSION,scriptName:'authority'}},serviceBindings:{SETTLEMENT:proofService},ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:String(12380+i),simple:{limit:50,period:60}}}}))
]}):new Miniflare({...app,cf:false,host:'127.0.0.1'});
const route=f=>'https://talaworks-api.ceintelly.com/api/v1/data-submissions/'+f.submissionId+'/attachment-reservations';
const post=(f,url,headers,body,edge='a')=>runtime.dispatchFetch(url,{method:'POST',headers:{authorization:'Bearer '+f.token,origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1',...(distributed?{'x-fixture-edge':edge}:{}),...headers},body});
const upload=(f,edge='a')=>post(f,route(f)+'/'+f.reservationId+'/transfer',{'content-type':'application/octet-stream','content-length':String(size),'x-talaworks-draft-revision':'1'},f.bytes,edge);
async function control(action){
 const r=await runtime.dispatchFetch('https://ci.invalid/fixture',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({action})});
 assert.equal(r.status,200,await r.clone().text());return r.json();
}
const receipt=async(f,r)=>{if(r.status!==200)assert.fail('upload status '+r.status+': '+await r.text());assert.deepEqual(await r.json(),f.receipt);};
let stopSample=()=>{};
try{
 if(distributed)assert.deepEqual(await control('provision'),{ok:true});
 for(const f of fixtures){const r=await post(f,route(f),{'content-type':'application/json'},JSON.stringify({expectedRevision:1,slotId,idempotencyKey:f.key,bytes:size,mime,sha256:f.sha256}));assert.equal(r.status,201,await r.clone().text());assert.equal((await r.json()).reservationId,f.reservationId);}
 if(errorParity){
  release();hold=null;
  const rejected=await upload(fixtures[0]);
  assert.equal(rejected.status,409,await rejected.clone().text());assert.deepEqual(await rejected.json(),{error:'ATTACHMENT_TRANSFER_UNCONFIRMED'});
  assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
  assert.deepEqual(classifications.map(x=>[fixtures.indexOf(x.f),x.verified]),[[0,true]]);
  assert.deepEqual(proofChecks.map(x=>[fixtures.indexOf(x.f),x.verified]),[[0,true]]);
  const read=fixtures[3],beforeRead=events.length;
  const denied=await runtime.dispatchFetch('https://talaworks-api.ceintelly.com'+downloadPath(read),{headers:{authorization:'Bearer '+read.token,origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1','x-fixture-edge':'b'}});
  assert.equal(denied.status,403,await denied.clone().text());assert.deepEqual(await denied.json(),{error:'ATTACHMENT_READ_UNAVAILABLE'});
  assert.equal(events.slice(beforeRead).some(op=>op.startsWith('b2_')),false);
  assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
  await receipt(fixtures[1],await upload(fixtures[1],'b'));
  const uncertain=await upload(fixtures[2]);
  assert.equal(uncertain.status,503,await uncertain.clone().text());assert.deepEqual(await uncertain.json(),{error:'SERVICE_UNAVAILABLE'});
  assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
  assert.deepEqual(classifications.map(x=>[fixtures.indexOf(x.f),x.verified]),[[0,true],[3,true],[2,false]]);
  assert.deepEqual(proofChecks.map(x=>[fixtures.indexOf(x.f),x.verified]),[[0,true],[3,true],[1,true]]);
  assert.deepEqual(fixtures[0].events,['tw_attachment_http_reserve','tw_attachment_http_claim']);
  assert.deepEqual(fixtures[1].events,expectedEvents);
  assert.deepEqual(fixtures[2].events,['tw_attachment_http_reserve','tw_attachment_http_claim','provider_upload']);
  assert.equal((await control('journal')).pending,false);
  console.log('PREPARED ADMISSION ERROR PARITY: exact claim and read rejection preserved, success reused capacity, uncertain provider error quarantined');
  return;
 }
 if(cancellation){
  const f=fixtures[0],url=await runtime.ready;
  assert.equal(url.protocol,'http:');assert.equal(url.hostname,'127.0.0.1');
  // Use a real loopback socket, not merely a fabricated AbortSignal.
  let clientError,receivedResponse=false;
  const client=httpRequest(new URL('/__fixture_cancel'+transferPath(f),url),{method:'POST',agent:false,headers:{'x-fixture-edge':'a',authorization:'Bearer '+f.token,origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1','content-type':'application/octet-stream','content-length':String(size),'x-talaworks-draft-revision':'1'}},r=>{receivedResponse=true;r.resume();});
  client.on('error',e=>{clientError=e;});
  const closed=new Promise(r=>client.once('close',r));
  client.setTimeout(12000,()=>client.destroy(Error('fixture socket timeout')));
  client.end(f.bytes);
  try{
   const until=Date.now()+8000;
   while(held<1&&!clientError&&!receivedResponse&&Date.now()<until)await new Promise(r=>setTimeout(r,10));
   assert.equal(held,1,'socket upload must reach held provider before disconnect');
   assert.ok(f.providerActive&&!f.stored);assert.equal(correlations.size,1);
   assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:0});
   assert.equal(receivedResponse,false);assert.equal(clientError,undefined);
   disconnected=true;
   client.destroy(Error('fixture client disconnected'));
   await closed;
   assert.equal(clientError?.message,'fixture client disconnected');assert.equal(receivedResponse,false);
   assert.ok(f.providerActive&&!f.stored,'mock provider still executing after client socket closes');
   const before=events.length;
   for(const other of [f,fixtures[1]]){
    const r=await upload(other,'b');assert.equal(r.status,429,await r.clone().text());assert.deepEqual(await r.json(),{error:'TRY_AGAIN_LATER'});
   }
   assert.equal(events.slice(before).some(op=>op.startsWith('tw_attachment_http_')||op.startsWith('b2_')||op==='token'),false);
   assert.equal(correlations.size,1);assert.equal(proofChecks.length,0);
   const state=await control('inspect');assert.equal(state.storage,1);assert.equal(state.cleanup,0);
   // Release the synthetic provider's hold only after observing the denial.
   release();hold=null;
   const stop=Date.now()+8000;
   while(f.providerActive&&Date.now()<stop)await new Promise(r=>setTimeout(r,10));
   assert.equal(f.providerActive,false);
   // If workerd canceled the entire invocation, the active lease can remain
   // held. If it continued, the verifier must deny any settlement attempt.
   // Neither outcome authorizes capacity release. Observe both without
   // claiming a particular signal or remote cancellation mechanism.
   let retained;
   for(let i=0;i<5;i++){
    await new Promise(r=>setTimeout(r,50));
    retained=await control('inspect');assert.equal(retained.storage,1);assert.equal(retained.cleanup,0);
   }
   assert.ok(proofChecks.every(x=>x.f===f&&x.verified===false));
   const after=events.length;
   const blocked=await upload(fixtures[1],'b');assert.equal(blocked.status,429,await blocked.clone().text());assert.deepEqual(await blocked.json(),{error:'TRY_AGAIN_LATER'});
   assert.equal(events.slice(after).some(op=>op.startsWith('tw_attachment_http_')||op.startsWith('b2_')||op==='token'),false);
   assert.equal(correlations.size,1);assert.equal(fixtures[1].claimed,false);
   assert.equal((await control('journal')).pending,false);
   console.log('PREPARED ADMISSION LOOPBACK DISCONNECT: '+JSON.stringify({socketClosed:true,receivedResponse,retained,providerCompleted:f.stored,canonicalCommit:f.committed,proofAttempts:proofChecks.length,events:f.events}));
  }finally{client.destroy();await closed;release();hold=null;}
  return;
 }
 if(distributed){
  let early;const pending=upload(fixtures[0]).then(r=>{early=r.status;return r;});
  void pending.catch(()=>{});
  try{
   const until=Date.now()+8000;while(held<1&&early===undefined&&Date.now()<until)await new Promise(r=>setTimeout(r,10));
   assert.equal(held,1,'actual bridge must reach held provider; early status '+early);
   assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:0});
   assert.equal(correlations.size,1);assert.equal(proofChecks.length,0);
   const before=events.length;
   for(const f of [fixtures[0],fixtures[1]]){
    const r=await upload(f,'b');assert.equal(r.status,429,await r.clone().text());assert.deepEqual(await r.json(),{error:'TRY_AGAIN_LATER'});
   }
   assert.equal(correlations.size,1);assert.equal(events.slice(before).some(op=>op.startsWith('tw_attachment_http_')||op.startsWith('b2_')||op==='token'),false);
   assert.equal(fixtures[1].claimed,false);
  }catch(e){
   console.error('BRIDGE PROOF first contention failed',JSON.stringify({early:early??null,held,correlations:correlations.size,proofChecks:proofChecks.length,events:fixtures[0].events}));
   release();hold=null;
   const response=await pending.catch(()=>null);
   if(response)console.error('BRIDGE PROOF first response',response.status,await response.text());
   throw e;
  }finally{release();hold=null;}
  await receipt(fixtures[0],await pending);
  assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
  await receipt(fixtures[1],await upload(fixtures[1],'b'));
  assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
  const uncertain=await upload(fixtures[2],'a');
  assert.equal(uncertain.status,503,await uncertain.clone().text());assert.deepEqual(await uncertain.json(),{error:'SERVICE_UNAVAILABLE'});
  assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
  assert.equal((await control('journal')).pending,false);
  assert.deepEqual(proofChecks.map(x=>[fixtures.indexOf(x.f),x.verified]),[[0,true],[1,true],[2,false]]);
  const before=events.length;
  const blocked=await upload(fixtures[1],'b');assert.equal(blocked.status,429);assert.deepEqual(await blocked.json(),{error:'TRY_AGAIN_LATER'});
  assert.equal(events.slice(before).some(op=>op.startsWith('tw_attachment_http_')||op.startsWith('b2_')||op==='token'),false);
  assert.equal(correlations.size,3);
  for(const f of fixtures){assert.ok(f.committed);assert.deepEqual(f.events,expectedEvents);}
  console.log('PREPARED ADMISSION + ACTUAL HTTP BRIDGE: held provider, cross-Worker denial, exact commit, independent synthetic evidence, reuse and quarantine passed');
  return;
 }
 stopSample=startWorkerdSample();
 const start=performance.now(),pending=[upload(fixtures[0]),upload(fixtures[1])];
 try{
  const until=Date.now()+8000;while(held<2&&Date.now()<until)await new Promise(r=>setTimeout(r,10));
  assert.equal(held,2,'two distinct maximum uploads must overlap at provider');
  const before=events.length;
  for(const f of [fixtures[0],fixtures[2]]){const r=await upload(f);assert.equal(r.status,429,await r.clone().text());assert.deepEqual(await r.json(),{error:'TRY_AGAIN_LATER'});}
  assert.equal(events.slice(before).some(op=>op.startsWith('tw_attachment_http_')||op.startsWith('b2_')||op==='token'),false);
  assert.equal(fixtures[2].claimed,false);
 }finally{release();hold=null;const results=await Promise.all(pending);for(let i=0;i<results.length;i++)await receipt(fixtures[i],results[i]);}
 await receipt(fixtures[2],await upload(fixtures[2]));
 for(const f of fixtures){assert.ok(f.committed);assert.deepEqual(f.events,['tw_attachment_http_reserve','tw_attachment_http_claim','provider_upload','tw_attachment_http_record_stored','provider_readback','tw_attachment_http_commit_verified']);}
 console.log('CONCURRENT MAXIMUM UPLOADS: 2 admitted, duplicate and third denied before claim/provider, third committed after reuse; '+Math.round(performance.now()-start)+' ms synthetic elapsed');
}finally{stopSample();release();await runtime.dispose();if(dir)rmSync(dir,{recursive:true,force:true});}
}
await exerciseUploads();
await exerciseUploads(true);
await exerciseUploads(true,true);
await exerciseUploads(true,false,true);

