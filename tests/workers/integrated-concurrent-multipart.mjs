// Actual integrated Worker, local synthetic providers only. Three disjoint
// actor/session/attachment scopes. Hold first-part provider acknowledgments
// after verifying bytes, then prove edge rejection and capacity reuse.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {generateKeyPair,exportJWK,SignJWT} from 'jose';
import {resolve} from 'node:path';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {createRequire} from 'node:module';
import {startWorkerdSample} from './workerd-process-sample.mjs';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
async function exerciseMultipart(distributed=false,completionFailure=null,staffDomain=false,recovery=false){
const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const origin='https://example.supabase.co',subject=uid(1),machineSession=uid(2),destinationId=uid(3),slotId=uid(4),size=10*1024*1024,partBytes=8*1024*1024,mime='text/plain';
const store={destinationId,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'fixture-transfer-key',applicationKey:'synthetic-transfer-secret-123'};
const fingerprint=createHash('sha256').update(JSON.stringify(['b2-native-v4-managed',destinationId,store.accountId,store.bucketId,store.prefix+destinationId+'/'])).digest('hex');
const mode='talaworks_managed',manifest=[{destinationId,mode,fingerprint}],g={bytes:size,partBytes,partCount:2};
const cfg={review:{enabled:true,reviewed:true,fileLifecycle:true,multipart:true,...(staffDomain?{staffPages:true,staffTransfers:true,staffMultipart:true}:{})},machine:{reviewed:true,issuanceReviewed:true,url:origin,publishableKey:'sb_publishable_fixture',purpose:'transfer',subject,email:'transfer@example.invalid',password:'x'.repeat(40)},managed:[store]};
const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
const {privateKey,publicKey}=await generateKeyPair('ES256'),jwk={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
const fixtures=Array.from({length:3},(_,n)=>{
 const i=100+n*20,bytes=Buffer.alloc(size,65+n),sha256=createHash('sha256').update(bytes).digest('hex');
 const f={token:'fixture-multipart-actor-'+n+'-000000000000',principal:uid(i),actorSession:uid(i+1),submissionId:uid(i+2),reservationId:uid(i+3),attachmentId:uid(i+4),objectId:uid(i+5),transferAttemptId:uid(i+6),sessionId:uid(i+7),attempts:[uid(i+8),uid(i+9)],providerId:'fixture-multipart-'+n,bytes,sha256,expiresAt:Date.now()+300000,events:[],parts:new Map(),state:'start_pending',provider:'absent',started:false,confirmed:0,pending:null,finished:false,committed:false};
 // Staff and applicant use separate canonical scope and revisions.
 f.draftId=staffDomain&&n<2?uid(i+10):null;
 f.caseRevision=f.draftId===null?3:7;
 f.name=store.prefix+destinationId+'/'+f.objectId;
 f.target={...g,sessionId:f.sessionId,objectId:f.objectId,destinationId,sha256,expiresAt:f.expiresAt};
 f.intents=[0,1].map(index=>{const offset=index*partBytes,b=bytes.subarray(offset,Math.min(offset+partBytes,size));return {partNumber:index+1,offset,bytes:b.length,sha1:createHash('sha1').update(b).digest('hex'),sha256:createHash('sha256').update(b).digest('hex')};});
 f.receipt={attachmentId:f.attachmentId,submissionId:f.submissionId,slotId,revision:4,bytes:size,mime,...(f.draftId===null?{}:{draftId:f.draftId})};
 return f;
});
const progress=f=>({...g,sessionId:f.sessionId,state:f.state,confirmedParts:f.confirmed,confirmedBytes:Math.min(size,f.confirmed*partBytes),pendingPart:f.pending});
const work=(f,action,partAttemptId=null)=>({action,progress:progress(f),target:f.target,transferAttemptId:f.transferAttemptId,fingerprint,mode,providerId:f.state==='start_pending'?null:f.providerId,partAttemptId,intents:action==='finish'?f.intents:[],finished:f.finished});
const file=(f,action)=>({accountId:store.accountId,bucketId:store.bucketId,fileName:f.name,action,contentLength:action==='start'?0:size,contentType:'application/octet-stream',contentSha1:'none',fileId:f.providerId,fileInfo:{tw_session_id:f.sessionId,tw_sha256:f.sha256}});
const find=(key,value)=>{const f=fixtures.find(x=>x[key]===value);assert.ok(f,'synthetic scope');return f;};
let issuance=0,release,held=0,hold=new Promise(r=>{release=r;});
let completionHold=null,releaseCompletion=()=>{},heldCompletion=null;
const holdCompletion=stage=>{heldCompletion=null;completionHold={stage,wait:new Promise(r=>{releaseCompletion=r;})};};
const tokens=new Set(),events=[],rpc='tw_attachment_http_multipart_',staffRpc='tw_attachment_http_staff_multipart_';
const rpcFor=f=>f.draftId===null?rpc:staffRpc;
const isRpc=op=>op.startsWith(rpc)||op.startsWith(staffRpc);
const scopeDenials=[];
const wrongDraft=uid(999);
const correlations=new Map(),classifications=[],settlements=[];
let recoveryTarget=null,recoveryMarker=null;
const recoveryChecks=[];
const recoveryRef=l=>({type:'reconciled',leaseId:l.leaseId,fence:l.fence,principalId:l.principalId,sessionId:l.sessionId,kind:l.kind});
const outcomeFor=c=>c.action==='commit'&&c.f.committed&&c.f.finished&&c.f.provider==='upload'&&c.f.readbackHash===c.f.sha256&&c.f.readbackBytes===size&&JSON.stringify(delta(c))===JSON.stringify(['lookup','work:status','readback','work:status','commit'])?'committed':c.action==='finish'&&c.f.provider==='upload'&&!c.f.finished&&!c.f.committed?'unrecorded-finish':'unknown';
// Local synthetic execution barrier. The test only stages the marker once
// its failed HTTP invocation has returned and its mock work is closed.
// It cannot establish cessation of an external provider or hosted process.
function stageRecovery(c){
 assert.ok(recovery&&c===recoveryTarget&&!c.settled&&!c.f.providerActive&&!recoveryMarker);
 assert.equal(outcomeFor(c),'committed');
 recoveryMarker=Object.freeze({lease:Object.freeze({...c.lease}),scope:Object.freeze({...c.scope}),outcome:'committed',canonical:Object.freeze({...snapshot(c.f)}),receipt:Object.freeze({...c.f.receipt}),sha256:c.f.readbackHash,bytes:c.f.readbackBytes});
}
const pathFor=(f,draft=f.draftId)=>'/api/v1/data-submissions/'+f.submissionId+(draft===null?'/attachment-reservations/':'/output-drafts/'+draft+'/output-reservations/')+f.reservationId+'/multipart';
const snapshot=f=>({started:f.started,state:f.state,provider:f.provider,confirmed:f.confirmed,pending:f.pending,parts:[...f.parts.keys()],finished:f.finished,committed:f.committed});
const noProvider=c=>!events.slice(c.eventOffset).some(op=>op.startsWith('b2_')||op==='fixture');
const delta=c=>c.f.events.slice(c.offset);
const noEffect=c=>c.action==='part'&&!c.f.providerActive&&JSON.stringify(snapshot(c.f))===JSON.stringify(c.before)&&JSON.stringify(delta(c))===JSON.stringify(['work:status'])&&noProvider(c);
const proofService=async req=>{
 try{
  const u=new URL(req.url);assert.equal(u.origin,'https://settlement.fixture.invalid');assert.equal(req.method,'POST');assert.equal(req.headers.get('authorization'),null);
  const a=await req.json();
  if(u.pathname==='/recovery-command'){
   assert.ok(recovery&&recoveryTarget);assert.ok(['exact','fence','session','kind'].includes(a.variant));
   const c=recoveryRef(recoveryTarget.lease);
   if(a.variant==='fence')c.fence++;
   if(a.variant==='session')c.sessionId=uid(998);
   if(a.variant==='kind')c.kind='read';
   return Response.json(c);
  }
  const l=a.lease;
  if(u.pathname==='/verify'&&a.command?.type==='reconciled'){
   assert.ok(recovery&&recoveryTarget);
   const c=recoveryTarget,f=c.f;
   assert.deepEqual(l,{...c.lease,phase:'quarantined'});assert.deepEqual(a.command,recoveryRef(c.lease));
   const m=recoveryMarker;
   const verified=!!m&&!c.settled&&!f.providerActive&&outcomeFor(c)==='committed'&&JSON.stringify(m.lease)===JSON.stringify(c.lease)&&JSON.stringify(m.scope)===JSON.stringify(c.scope)&&JSON.stringify(m.canonical)===JSON.stringify(snapshot(f))&&JSON.stringify(m.receipt)===JSON.stringify(f.receipt)&&m.sha256===f.sha256&&m.bytes===size;
   recoveryChecks.push(verified);
   return Response.json({verified});
  }
  assert.ok(l);assert.equal(Object.keys(l).sort().join(','),'expiresAt,fence,kind,leaseId,phase,principalId,sessionId');assert.equal(l.phase,'active');assert.ok(Number.isSafeInteger(l.fence)&&l.fence>0);assert.equal(l.expiresAt,300100);
  const f=find('principal',l.principalId);assert.equal(l.sessionId,f.actorSession);
  if(u.pathname==='/start'){
   assert.equal(a.method,'POST');assert.ok(!correlations.has(l.leaseId));
   if(recoveryMarker&&f===recoveryTarget.f)assert.ok(l.fence>recoveryMarker.lease.fence,'old execution fence must not reenter the synthetic ledger');
   const action=a.path===pathFor(f)?'begin':a.path===pathFor(f)+'/'+f.sessionId+'/status'?'status':a.path===pathFor(f)+'/'+f.sessionId+'/part'?'part':a.path===pathFor(f)+'/'+f.sessionId+'/finish'?'finish':a.path===pathFor(f)+'/'+f.sessionId+'/commit'?'commit':null;
   // For the explicit negative case only, allow the actual application to
   // see a syntactically valid but unauthorized output draft. Do not
   // authorize settlement for that scope even if an error response exists.
   const wrong=staffDomain&&completionFailure==='scope'&&f===fixtures[1]&&a.path===pathFor(f,wrongDraft)+'/'+f.sessionId+'/status';
   assert.ok(action||wrong);assert.equal(l.kind,action==='status'||wrong?'read':'write');
   correlations.set(l.leaseId,{f,lease:l,action:wrong?'wrong-draft':action,scope:{path:a.path,method:a.method},before:snapshot(f),offset:f.events.length,eventOffset:events.length,classified:false,settled:false});
   return new Response(null,{status:204});
  }
  const c=correlations.get(l.leaseId);assert.ok(c);assert.deepEqual(c.lease,l);assert.equal(c.f,f);assert.equal(c.settled,false);
  if(u.pathname==='/classify'){
   assert.deepEqual(a.scope,c.scope);assert.deepEqual(a.outcome,{status:400,error:'INVALID_REQUEST'});
   assert.equal(c.classified,false);const verified=noEffect(c);
   c.classified=verified;classifications.push({f,verified});return Response.json({verified});
  }
  assert.equal(u.pathname,'/verify');assert.notEqual(c.action,'wrong-draft','unauthorized scope must not settle');
  const {phase,expiresAt,...ref}=l;assert.deepEqual(a.command,{type:'settled',...ref});
  assert.equal(!!f.providerActive,false);
  if(c.action==='begin'){
   assert.deepEqual(delta(c),['begin','record:start']);assert.ok(!c.before.started&&f.started&&f.provider==='start'&&f.state==='uploading'&&f.confirmed===0&&f.pending===null&&f.parts.size===0);
  }else if(c.action==='status'){
   assert.deepEqual(delta(c),['work:status']);assert.deepEqual(snapshot(f),c.before);assert.ok(noProvider(c));
  }else if(c.action==='finish'){
   if(c.before.finished){
    assert.deepEqual(delta(c),['work:finish']);assert.deepEqual(snapshot(f),c.before);assert.ok(noProvider(c));
   }else{
    assert.deepEqual(delta(c),['work:finish','provider-finish','record:finish']);
    assert.equal(c.before.provider,'start');assert.equal(c.before.confirmed,2);assert.equal(f.provider,'upload');assert.ok(f.finished&&!f.committed);assert.equal(f.state,'finalize_pending');
   }
  }else if(c.action==='commit'){
   if(c.before.committed){
    assert.deepEqual(delta(c),['lookup']);assert.deepEqual(snapshot(f),c.before);assert.ok(noProvider(c));
   }else{
    assert.deepEqual(delta(c),['lookup','work:status','readback','work:status','commit']);
    assert.ok(c.before.finished&&!c.before.committed&&f.committed&&f.finished);assert.equal(f.provider,'upload');
    assert.equal(f.readbackHash,f.sha256);assert.equal(f.readbackBytes,size);
   }
  }else if(c.classified){
   assert.ok(noEffect(c));
  }else{
   const n=c.before.confirmed+1;
   assert.deepEqual(delta(c),['work:status','work:status','work:part','provider-part:'+n,'record:part']);
   assert.equal(f.confirmed,n);assert.equal(f.pending,null);assert.ok(f.parts.has(n));
  }
  c.settled=true;settlements.push({f,action:c.action,classified:c.classified});return Response.json({verified:true});
 }catch(e){console.error('MULTIPART PROOF fixture assertion failed',e);return Response.json({verified:false},{status:503});}
};
const outboundService=async req=>{
 const u=new URL(req.url),op=u.pathname.split('/').at(-1),auth=req.headers.get('authorization');events.push(op);
 if(u.origin===origin){
  if(op==='user'||op==='tw_c2_session'){
   const f=find('token',auth?.slice(7));assert.equal(auth,'Bearer '+f.token);
   return Response.json(op==='user'?{id:f.principal,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01',is_anonymous:false}:{principal:{principalId:f.principal},session:{principalId:f.principal,sessionId:f.actorSession,authMethod:'native_tala'},identities:[{}]});
  }
  if(op==='token'){
   assert.equal(auth,null);assert.equal(u.search,'?grant_type=password');assert.deepEqual(await req.json(),{email:'transfer@example.invalid',password:'x'.repeat(40)});
   const now=Math.floor(Date.now()/1000),token=await new SignJWT({iss:origin+'/auth/v1',aud:'authenticated',role:'tw_attachment_http_transfer',sub:subject,session_id:machineSession,is_anonymous:false,iat:now,exp:now+240,jti:'fixture-'+(++issuance)}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
   tokens.add('Bearer '+token);return Response.json({access_token:token,refresh_token:'fixture-refresh-'+issuance,token_type:'bearer',user:{id:subject}});
  }
  if(op==='jwks.json'){assert.equal(auth,null);return Response.json({keys:[jwk]});}
  assert.ok(tokens.has(auth));assert.ok(isRpc(op),op);
  const a=await req.json();assert.deepEqual(a.p_manifest,manifest);const prefix=op.startsWith(staffRpc)?staffRpc:rpc,kind=op.slice(prefix.length);
  const f=kind==='record'?find('sessionId',a.p_session):find('submissionId',a.p_submission);
  assert.equal(prefix,rpcFor(f),'applicant/staff RPC namespace must match canonical domain');
  if(kind!=='record'&&a.p_draft!==f.draftId){
   assert.ok(staffDomain&&completionFailure==='scope'&&f===fixtures[1]&&kind==='work'&&a.p_kind==='status'&&a.p_draft===wrongDraft);
   assert.equal(a.p_actor,f.principal);assert.equal(a.p_actor_session,f.actorSession);assert.equal(a.p_res,f.reservationId);assert.equal(a.p_session,f.sessionId);assert.equal(a.p_case_revision,f.caseRevision);assert.equal(a.p_revision,3);
   scopeDenials.push({f,draft:a.p_draft});
   return Response.json({code:'42501',message:'synthetic draft scope denied'},{status:403});
  }
  f.events.push(kind==='work'?'work:'+a.p_kind:kind==='record'?'record:'+a.p_kind:kind);
  if(kind==='record'){
   assert.equal(Object.hasOwn(a,'p_actor'),false);assert.equal(a.p_session,f.sessionId);assert.equal(a.p_attempt,f.transferAttemptId);assert.equal(a.p_object,f.objectId);assert.equal(a.p_destination,destinationId);assert.equal(a.p_provider,f.providerId);assert.equal(a.p_fingerprint,fingerprint);assert.equal(a.p_mode,mode);
   if(a.p_kind==='start'){assert.equal(f.provider,'start');f.state='uploading';}
   else if(a.p_kind==='part'){
    const i=f.intents[f.confirmed];assert.equal(a.p_part_attempt,f.attempts[i.partNumber-1]);assert.deepEqual([a.p_number,a.p_bytes,a.p_sha1,a.p_sha256],[i.partNumber,i.bytes,i.sha1,i.sha256]);assert.ok(f.parts.has(i.partNumber));f.confirmed++;f.pending=null;
   }else{assert.equal(a.p_kind,'finish');assert.equal(f.provider,'upload');assert.equal(a.p_bytes,size);assert.equal(a.p_sha256,f.sha256);f.finished=true;}
   return Response.json(progress(f));
  }
  assert.equal(a.p_actor,f.principal);assert.equal(a.p_actor_session,f.actorSession);assert.equal(a.p_submission,f.submissionId);assert.equal(a.p_draft,f.draftId);assert.equal(a.p_res,f.reservationId);assert.equal(a.p_case_revision,f.caseRevision);assert.equal(a.p_revision,3);
  if(kind==='begin'){assert.equal(f.started,false);f.started=true;return Response.json(work(f,'start'));}
  assert.equal(a.p_session,f.sessionId);
  if(kind==='lookup')return Response.json(f.committed?f.receipt:null);
  if(kind==='commit'){
   assert.ok(f.finished&&f.provider==='upload'&&!f.committed);assert.equal(a.p_generation,f.providerId);assert.equal(a.p_bytes,size);assert.equal(a.p_sha256,f.sha256);assert.equal(a.p_expires_ms,f.expiresAt);f.committed=true;
   if(completionFailure){
    assert.equal(f.readbackHash,f.sha256);assert.equal(f.readbackBytes,size);
    if(completionHold?.stage==='commit'&&f===fixtures[0]){f.providerActive=true;heldCompletion='commit';try{await completionHold.wait;}finally{f.providerActive=false;}}
    if(completionFailure==='commit'&&f===fixtures[1])return Response.json({error:'synthetic lost canonical commit acknowledgment'},{status:503});
   }
   return Response.json(f.receipt);
  }
  assert.equal(kind,'work');
  if(a.p_kind==='status')return Response.json(work(f,'status'));
  if(a.p_kind==='part'){
   const i=f.intents[a.p_part-1];assert.ok(i);assert.deepEqual([a.p_offset,a.p_bytes,a.p_sha1,a.p_sha256],[i.offset,i.bytes,i.sha1,i.sha256]);
   if(f.confirmed>=i.partNumber)return Response.json(work(f,'confirmed',f.attempts[i.partNumber-1]));
   assert.equal(i.partNumber,f.confirmed+1);assert.equal(f.pending,null);f.pending=i.partNumber;return Response.json(work(f,'write',f.attempts[i.partNumber-1]));
  }
  assert.equal(a.p_kind,'finish');assert.equal(f.confirmed,2);
  if(completionFailure&&f.finished){assert.equal(f.state,'finalize_pending');return Response.json(work(f,'finished'));}
  assert.equal(f.state,'uploading');f.state='finalize_pending';return Response.json(work(f,'finish'));
 }
 if(op==='b2_authorize_account'){
  assert.equal(auth,'Basic '+Buffer.from(store.keyId+':'+store.applicationKey).toString('base64'));
  return Response.json({accountId:store.accountId,authorizationToken:'transfer-provider-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:store.bucketId}],namePrefix:store.prefix+destinationId+'/',capabilities:['listFiles','readFiles','writeFiles','listBuckets']}}}});
 }
 if(op==='b2_download_file_by_id'){
  assert.equal(auth,'transfer-provider-token');const f=find('providerId',u.searchParams.get('fileId'));assert.ok(f.finished&&f.provider==='upload');f.events.push('readback');
  const bytes=completionFailure?Buffer.concat([f.partBodies.get(1),f.partBodies.get(2)]):f.bytes;
  if(completionFailure){f.readbackHash=createHash('sha256').update(bytes).digest('hex');f.readbackBytes=bytes.length;assert.equal(f.readbackHash,f.sha256);assert.equal(f.readbackBytes,size);}
  return new Response(bytes,{headers:{'X-Bz-File-Id':f.providerId,'X-Bz-File-Name':f.name,'Content-Length':String(size)}});
 }
 if(u.hostname==='pod-fixture.backblaze.com'){
  const f=find('providerId',u.pathname.split('/')[4]);assert.equal(auth,'fixture-part-token');assert.equal(u.pathname,'/b2api/v4/b2_upload_part/'+f.providerId+'/fixture');
  const i=f.intents[Number(req.headers.get('x-bz-part-number'))-1],body=Buffer.from(await req.arrayBuffer());
  assert.equal(f.pending,i.partNumber);assert.equal(f.provider,'start');assert.equal(f.parts.has(i.partNumber),false);assert.equal(req.headers.get('x-bz-content-sha1'),i.sha1);assert.equal(body.length,i.bytes);assert.equal(createHash('sha256').update(body).digest('hex'),i.sha256);
  f.events.push('provider-part:'+i.partNumber);
  f.providerActive=true;
  try{if(hold&&i.partNumber===1){held++;await hold;}}finally{f.providerActive=false;}
  if(distributed&&!completionFailure&&f===fixtures[2])return Response.json({error:'synthetic uncertain part outcome'},{status:503});
  if(completionFailure){f.partBodies??=new Map();assert.ok(!f.partBodies.has(i.partNumber));f.partBodies.set(i.partNumber,body);}
  const row={fileId:f.providerId,partNumber:i.partNumber,contentLength:i.bytes,contentSha1:i.sha1};f.parts.set(i.partNumber,row);return Response.json(row);
 }
 assert.equal(auth,'transfer-provider-token');
 const a=await req.json();
 if(op==='b2_list_buckets')return Response.json({buckets:[{bucketId:store.bucketId,bucketType:'allPrivate'}]});
 if(op==='b2_list_unfinished_large_files'){const f=find('name',a.namePrefix);return Response.json({files:f.provider==='start'?[file(f,'start')]:[],nextFileId:null});}
 if(op==='b2_list_file_versions'){const f=find('name',a.prefix);return Response.json({files:f.provider==='absent'?[]:[file(f,f.provider)],nextFileId:null,nextFileName:null});}
 if(op==='b2_start_large_file'){
  const f=find('name',a.fileName);assert.ok(f.started&&f.provider==='absent');assert.deepEqual(a,{bucketId:store.bucketId,fileName:f.name,contentType:'application/octet-stream',fileInfo:{tw_session_id:f.sessionId,tw_sha256:f.sha256}});f.provider='start';return Response.json(file(f,'start'));
 }
 const f=find('providerId',a.fileId);
 if(op==='b2_list_parts'){
  const rows=[...f.parts.values()].filter(x=>x.partNumber>=a.startPartNumber),selected=rows.slice(0,a.maxPartCount);return Response.json({parts:selected,nextPartNumber:rows.length>selected.length?rows[selected.length].partNumber:null});
 }
 if(op==='b2_get_upload_part_url')return Response.json({fileId:f.providerId,authorizationToken:'fixture-part-token',uploadUrl:'https://pod-fixture.backblaze.com/b2api/v4/b2_upload_part/'+f.providerId+'/fixture'});
 if(op==='b2_finish_large_file'){
  assert.equal(f.provider,'start');assert.equal(f.state,'finalize_pending');assert.deepEqual(a,{fileId:f.providerId,partSha1Array:f.intents.map(i=>i.sha1)});
  f.events.push('provider-finish');f.provider='upload';
  if(completionFailure){
   assert.equal(f.parts.size,2);assert.equal(f.partBodies.size,2);
   if(completionHold?.stage==='finish'&&f===fixtures[0]){f.providerActive=true;heldCompletion='finish';try{await completionHold.wait;}finally{f.providerActive=false;}}
   if(completionFailure==='finish'&&f===fixtures[1])return Response.json({error:'synthetic lost provider finish acknowledgment'},{status:503});
  }
  return Response.json(file(f,'upload'));
 }
 assert.equal(op,'b2_get_file_info');assert.equal(f.provider,'upload');return Response.json(file(f,'upload'));
};
const common={modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],outboundService};
const app={...common,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'integrated-storage-test.mjs'),bindings:{...flags,INTEGRATED_STORAGE_FIXTURE:JSON.stringify(cfg)},ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:'12363',simple:{limit:50,period:60}}}};
const dir=distributed?mkdtempSync(resolve(tmpdir(),'tw-multipart-admission-')):undefined;
const classes={ADMISSION:{className:'EdgeAdmissionFixture',useSQLite:true},JOURNAL:{className:'EdgeJournalFixture',useSQLite:true},EVIDENCE:{className:'EdgeEvidenceFixture',useSQLite:true}};
const make=()=>distributed?new Miniflare({cf:false,host:'127.0.0.1',durableObjectsPersist:dir,workers:[
 {...common,name:'authority',scriptPath:resolve(process.env.WORKERS_TEST_DIR,'storage-admission-do-test.mjs'),bindings:{FIXTURE_ROLE:'authority',FIXTURE_PROVIDER_SETTLEMENT:'true',...(recovery?{FIXTURE_PROVIDER_RECOVERY:'true'}:{})},durableObjects:classes,serviceBindings:{EDGE_A:'bridge-a',EDGE_B:'bridge-b',SETTLEMENT:proofService}},
 ...['bridge-a','bridge-b'].map((name,i)=>({...app,name,bindings:{...app.bindings,FIXTURE_PROVIDER_SETTLEMENT:'true',FIXTURE_ERROR_PARITY:'true'},durableObjects:{ADMISSION:{...classes.ADMISSION,scriptName:'authority'}},serviceBindings:{SETTLEMENT:proofService},ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:String(12390+i),simple:{limit:50,period:60}}}}))
]}):new Miniflare({...app,cf:false,host:'127.0.0.1'});
let runtime=make();
async function control(action,extra={},status=200){
 const r=await runtime.dispatchFetch('https://ci.invalid/fixture',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({action,...extra})});
 const body=await r.json();assert.equal(r.status,status,JSON.stringify(body));return body;
}
const route=f=>'https://talaworks-api.ceintelly.com'+pathFor(f);
const post=(f,suffix='',headers={},body,edge='a')=>runtime.dispatchFetch(route(f)+suffix,{method:'POST',headers:{...(distributed?{'x-fixture-edge':edge}:{}),authorization:'Bearer '+f.token,origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1','x-talaworks-draft-revision':'3','x-talaworks-case-revision':String(f.caseRevision),...headers},...(body===undefined?{}:{body})});
const upload=(f,n,edge='a')=>{const i=f.intents[n-1];return post(f,'/'+f.sessionId+'/part',{'content-type':'application/octet-stream','content-length':String(i.bytes),'x-talaworks-part-number':String(n),'x-talaworks-part-offset':String(i.offset)},f.bytes.subarray(i.offset,i.offset+i.bytes),edge);};
const ok=async r=>{if(r.status!==200)assert.fail('multipart status '+r.status+': '+await r.text());return r.json();};
// Consume each response before making another dispatch. Avoid retaining
// multiple unread Miniflare response bodies across competing requests.
const expectError=async(r,status,error)=>{
 const body=await r.text();
 assert.equal(r.status,status,body);
 assert.deepEqual(JSON.parse(body),{error});
};
let stopSample=()=>{};
try{
 if(distributed)assert.deepEqual(await control('provision'),{ok:true});
 // These sessions represent pre-authorized synthetic reservations, not
 // proof of live reservation SQL acceptance.
 for(const f of fixtures)assert.equal((await ok(await post(f))).state,'uploading');
 if(distributed&&completionFailure){
  const [a,b,c]=fixtures;
  release();hold=null;
  const empty=async()=>assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
  const call=(f,action,edge='a')=>post(f,'/'+f.sessionId+'/'+action,{},undefined,edge);
  if(staffDomain){
   assert.ok(a.draftId&&b.draftId&&a.draftId!==b.draftId&&c.draftId===null);
   assert.deepEqual(await ok(await call(a,'status','b')),progress(a));
   assert.deepEqual(await ok(await call(c,'status','b')),progress(c));
   const bad=await post(a,'/'+a.sessionId+'/part',{'content-type':'application/octet-stream','content-length':'1','x-talaworks-part-number':'1','x-talaworks-part-offset':'0'},Uint8Array.of(65));
   await expectError(bad,400,'INVALID_REQUEST');
   assert.deepEqual(classifications.map(x=>[fixtures.indexOf(x.f),x.verified]),[[0,true]]);
   await empty();
  }
  for(const f of [a,b]){
   assert.equal((await ok(await upload(f,1,'a'))).confirmedParts,1);
   assert.equal((await ok(await upload(f,2,'b'))).confirmedBytes,size);
   await empty();
  }
  // Hold an actual acknowledgement after synthetic provider/canonical
  // mutation. Cross-edge duplicate and distinct actor requests must fail
  // before any new canonical or provider call.
  const heldOperation=async(stage,expected)=>{
   holdCompletion(stage);let early;
   const pending=call(a,stage).then(r=>{early=r.status;return r;});void pending.catch(()=>{});
   try{
    const until=Date.now()+8000;while(heldCompletion!==stage&&early===undefined&&Date.now()<until)await new Promise(r=>setTimeout(r,10));
    assert.equal(heldCompletion,stage,'held '+stage+' acknowledgement, early '+early);
    assert.ok(a.providerActive);
    assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:0});
    const before=events.length,proofs=settlements.length;
    for(const run of [()=>call(a,stage,'b'),()=>call(b,stage,'b'),()=>call(c,'status','b')])await expectError(await run(),429,'TRY_AGAIN_LATER');
    assert.equal(events.slice(before).some(op=>isRpc(op)||op.startsWith('b2_')||op==='token'),false);
    assert.equal(settlements.length,proofs);
   }catch(e){
    releaseCompletion();completionHold=null;
    try{const r=await pending;console.error('MULTIPART COMPLETION held failure',stage,r.status,await r.text());}catch{}
    throw e;
   }finally{releaseCompletion();completionHold=null;}
   assert.deepEqual(await ok(await pending),expected());
   await empty();
  };
  await heldOperation('finish',()=>({progress:progress(a),uploadFinished:true}));
  assert.ok(a.finished&&!a.committed);
  const beforeFinish=events.length;
  assert.deepEqual(await ok(await call(a,'finish','b')),{progress:progress(a),uploadFinished:true});
  assert.equal(events.slice(beforeFinish).some(op=>op.startsWith('b2_')),false);
  await heldOperation('commit',()=>a.receipt);
  assert.ok(a.committed);
  const beforeReplay=events.length;
  assert.deepEqual(await ok(await call(a,'commit','b')),a.receipt);
  assert.equal(events.slice(beforeReplay).some(op=>op.startsWith('b2_')||op===rpcFor(a)+'commit'),false);
  assert.equal(a.events.filter(x=>x==='provider-finish').length,1);
  assert.equal(a.events.filter(x=>x==='readback').length,1);
  assert.equal(a.events.filter(x=>x==='commit').length,1);
  await empty();
  if(completionFailure==='scope'){
   // Exercise actual staff authorization with a different output draft,
   // without altering the authorized actor/session or other identifiers.
   const prior=snapshot(b),before=events.length,proofs=settlements.length;
   const denied=await runtime.dispatchFetch('https://talaworks-api.ceintelly.com'+pathFor(b,wrongDraft)+'/'+b.sessionId+'/status',{method:'POST',headers:{'x-fixture-edge':'b',authorization:'Bearer '+b.token,origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1','x-talaworks-draft-revision':'3','x-talaworks-case-revision':String(b.caseRevision)}});
   await expectError(denied,503,'SERVICE_UNAVAILABLE');
   assert.deepEqual(scopeDenials,[{f:b,draft:wrongDraft}]);
   assert.deepEqual(snapshot(b),prior);
   assert.equal(events.slice(before).filter(isRpc).join(','),staffRpc+'work');
   assert.equal(events.slice(before).some(op=>op.startsWith('b2_')),false);
   assert.equal(settlements.length,proofs);
   assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
   assert.equal(correlations.size,settlements.length+1);
   assert.equal((await control('journal')).pending,false);
   const after=events.length;
   await expectError(await call(b,'status','a'),429,'TRY_AGAIN_LATER');
   await expectError(await call(c,'status','a'),429,'TRY_AGAIN_LATER');
   assert.equal(events.slice(after).some(op=>isRpc(op)||op.startsWith('b2_')||op==='token'),false);
   console.log('PREPARED STAFF MULTIPART SCOPE: distinct revisions, exact draft receipt, applicant isolation, wrong draft rejected without provider and quarantined');
   return;
  }
  if(completionFailure==='commit'){
   assert.equal((await ok(await call(b,'finish','b'))).uploadFinished,true);
   await empty();
  }
  const proofs=settlements.length,offset=b.events.length;
  await expectError(await call(b,completionFailure,'b'),503,'SERVICE_UNAVAILABLE');
  assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
  assert.equal(settlements.length,proofs);assert.equal(classifications.length,staffDomain?1:0);
  if(completionFailure==='finish'){
   assert.deepEqual(b.events.slice(offset),['work:finish','provider-finish']);assert.equal(b.provider,'upload');assert.ok(!b.finished&&!b.committed);
  }else{
   assert.deepEqual(b.events.slice(offset),['lookup','work:status','readback','work:status','commit']);assert.ok(b.finished&&b.committed);
  }
  const before=events.length;
  await expectError(await call(b,completionFailure,'a'),429,'TRY_AGAIN_LATER');
  await expectError(await call(c,'status','a'),429,'TRY_AGAIN_LATER');
  assert.equal(events.slice(before).some(op=>isRpc(op)||op.startsWith('b2_')||op==='token'),false);
  assert.equal((await control('journal')).pending,false);
  assert.equal(correlations.size,settlements.length+1);
  console.log('PREPARED '+(staffDomain?'STAFF ':'')+'MULTIPART COMPLETION: finish/commit acknowledged, replay without provider, lost '+completionFailure+' acknowledgment quarantined');
  if(recovery){
   const unmatched=[...correlations.values()].filter(x=>!x.settled);
   assert.equal(unmatched.length,1);recoveryTarget=unmatched[0];assert.equal(recoveryTarget.f,b);assert.equal(recoveryTarget.action,completionFailure);
   // The same canonical outcome is insufficient without independent evidence.
   await control('reconcileProvider',{},503);
   assert.deepEqual(recoveryChecks,[false]);assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
   if(completionFailure==='finish'){
    assert.equal(outcomeFor(recoveryTarget),'unrecorded-finish');
    assert.equal(recoveryMarker,null);
    await control('reconcileProvider',{},503);
    assert.deepEqual(recoveryChecks,[false,false]);assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
    console.log('PREPARED MULTIPART RECOVERY: unrecorded provider finish remains quarantined');
    return;
   }
   stageRecovery(recoveryTarget);
   const checkpoint=await control('journal');assert.equal(checkpoint.pending,false);
   // Restart local Workers and SQLite authority; synthetic provider ledger
   // remains in the host test process, not an independent hosted store.
   await runtime.dispose();runtime=make();
   assert.deepEqual(await control('journal'),checkpoint);
   for(const variant of ['fence','session','kind'])assert.deepEqual(await control('reconcileProvider',{variant}),{code:'conflict'});
   assert.deepEqual(recoveryChecks,[false]);
   assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
   // Lost response from the operator action after durable release.
   await control('reconcileProviderLostAck',{},503);
   assert.deepEqual(recoveryChecks,[false,true]);
   await empty();
   const released=await control('journal');assert.equal(released.pending,false);
   await runtime.dispose();runtime=make();
   assert.deepEqual(await control('journal'),released);await empty();
   assert.deepEqual(await control('reconcileProvider'),{code:'absent'});
   assert.deepEqual(recoveryChecks,[false,true]);
   const replayOffset=b.events.length,providerOffset=events.length;
   assert.deepEqual(await ok(await call(b,'commit','a')),b.receipt);
   assert.deepEqual(b.events.slice(replayOffset),['lookup']);
   assert.equal(events.slice(providerOffset).some(op=>op.startsWith('b2_')||op===rpcFor(b)+'commit'),false);
   await empty();
   assert.deepEqual(await ok(await call(c,'status','b')),progress(c));
   await empty();
   assert.equal((await control('journal')).pending,false);
   console.log('PREPARED MULTIPART RECOVERY: committed receipt, exact synthetic barrier, lost recovery acknowledgment, restart and read-only replay passed');
  }
  return;
 }
 if(distributed){
  assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
  const [a,b,c]=fixtures;
  assert.deepEqual(await ok(await post(a,'/'+a.sessionId+'/status',{},undefined,'b')),progress(a));
  // Valid edge framing, invalid geometry against canonical session progress.
  // No part claim or provider mutation should occur.
  const bad=await post(a,'/'+a.sessionId+'/part',{'content-type':'application/octet-stream','content-length':'1','x-talaworks-part-number':'1','x-talaworks-part-offset':'0'},Uint8Array.of(65));
  await expectError(bad,400,'INVALID_REQUEST');
  assert.deepEqual(classifications.map(x=>[fixtures.indexOf(x.f),x.verified]),[[0,true]]);
  assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
  let early;
  const pending=upload(a,1).then(r=>{early=r.status;return r;});void pending.catch(()=>{});
  try{
   const until=Date.now()+8000;while(held<1&&early===undefined&&Date.now()<until)await new Promise(r=>setTimeout(r,10));
   assert.equal(held,1,'actual multipart provider hold; early status '+early);assert.ok(a.providerActive);
   assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:0});
   const before=events.length;
   for(const run of [()=>upload(a,1,'b'),()=>upload(b,1,'b'),()=>post(b,'/'+b.sessionId+'/status',{},undefined,'b')]){
    await expectError(await run(),429,'TRY_AGAIN_LATER');
   }
   assert.equal(events.slice(before).some(op=>isRpc(op)||op.startsWith('b2_')||op==='token'),false);
   assert.equal(b.pending,null);
  }catch(e){
   console.error('PREPARED MULTIPART contention failed',JSON.stringify({early:early??null,held,correlations:correlations.size,settlements:settlements.length,events:a.events}));
   release();hold=null;
   try{const response=await pending;console.error('PREPARED MULTIPART held response',response.status,await response.text());}catch{}
   throw e;
  }finally{release();hold=null;}
  assert.equal((await ok(await pending)).confirmedParts,1);
  assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
  assert.equal((await ok(await upload(b,1,'b'))).confirmedParts,1);
  const failed=await upload(c,1);
  await expectError(failed,503,'SERVICE_UNAVAILABLE');
  assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
  assert.equal(c.pending,1);assert.equal(c.confirmed,0);assert.equal(c.parts.size,0);
  assert.deepEqual(c.events,['begin','record:start','work:status','work:status','work:part','provider-part:1']);
  assert.deepEqual(settlements.map(x=>[fixtures.indexOf(x.f),x.action,x.classified]),[[0,'begin',false],[1,'begin',false],[2,'begin',false],[0,'status',false],[0,'part',true],[0,'part',false],[1,'part',false]]);
  assert.equal(correlations.size,8);assert.equal(classifications.length,1);
  const before=events.length;const denied=await post(b,'/'+b.sessionId+'/status',{},undefined,'b');
  await expectError(denied,429,'TRY_AGAIN_LATER');
  assert.equal(events.slice(before).some(op=>isRpc(op)||op.startsWith('b2_')||op==='token'),false);
  assert.equal((await control('journal')).pending,false);
  console.log('PREPARED MULTIPART BRIDGE: exact begin/status, geometry 400 without effect, held-part contention, reuse and uncertain part quarantine passed');
  return;
 }
 stopSample=startWorkerdSample('MULTIPART WORKERD PROCESS SAMPLE');
 const start=performance.now(),pending=fixtures.slice(0,2).map(f=>upload(f,1));
 try{
  const until=Date.now()+10000;while(held<2&&Date.now()<until)await new Promise(r=>setTimeout(r,10));
  assert.equal(held,2,'two maximum preferred-size parts must overlap at provider');
  const before=events.length;
  for(const f of [fixtures[0],fixtures[2]]){const r=await upload(f,1);assert.equal(r.status,429,await r.clone().text());assert.deepEqual(await r.json(),{error:'TRY_AGAIN_LATER'});}
  assert.equal(events.slice(before).some(x=>x.startsWith(rpc)||x.startsWith('b2_')||x==='token'),false);
  assert.equal(fixtures[2].pending,null);
 }finally{release();hold=null;const results=await Promise.all(pending);for(const r of results)assert.equal((await ok(r)).confirmedParts,1);}
 assert.equal((await ok(await upload(fixtures[2],1))).confirmedParts,1);
 // Limit the process sample to the comparable overlapping first-part phase
 // and slot reuse; finish/commit readback is separately checked below.
 stopSample();stopSample=()=>{};
 console.log('CONCURRENT MAXIMUM MULTIPART PARTS: 2 admitted, duplicate and third denied before RPC/provider, third admitted after reuse; '+Math.round(performance.now()-start)+' ms synthetic elapsed');
 for(const f of fixtures){
  const n=events.length;assert.equal((await ok(await upload(f,1))).confirmedParts,1);assert.equal(events.slice(n).some(x=>x.startsWith('b2_')),false);
  assert.equal((await ok(await upload(f,2))).confirmedBytes,size);
  assert.equal((await ok(await post(f,'/'+f.sessionId+'/finish'))).uploadFinished,true);
  assert.deepEqual(await ok(await post(f,'/'+f.sessionId+'/commit')),f.receipt);
  assert.ok(f.committed);assert.equal(f.parts.size,2);
  assert.equal(f.events.filter(x=>x.startsWith('provider-part:')).length,2);
  assert.equal(f.events.filter(x=>x==='readback').length,1);
  assert.equal(f.events.filter(x=>x==='commit').length,1);
 }
 console.log('CONCURRENT MULTIPART COMPLETION: three 10 MiB objects committed after exact two-part transfer and readback');
}finally{stopSample();release();releaseCompletion();await runtime.dispose();if(dir)rmSync(dir,{recursive:true,force:true});}
}
await exerciseMultipart();
await exerciseMultipart(true);
await exerciseMultipart(true,'finish');
await exerciseMultipart(true,'commit');
await exerciseMultipart(true,'commit',true);
await exerciseMultipart(true,'scope',true);
await exerciseMultipart(true,'finish',false,true);
await exerciseMultipart(true,'commit',true,true);

