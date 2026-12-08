import test from 'node:test';
import assert from 'node:assert/strict';
import {createStorageEdgeDispatcher} from '../src/workers/storage-edge-policy.ts';
import {createStorageEdgeAdmission} from '../src/workers/storage-edge-admission.ts';
import {storageRoute} from '../src/workers/storage-routes.ts';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence} from '../src/workers/distributed-admission-authority.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const base='https://talaworks-api.ceintelly.com/api/v1/data-submissions/'+uid(1),app=base+'/attachment-reservations/'+uid(2),staff=base+'/output-drafts/'+uid(3)+'/output-reservations/'+uid(2),mp=app+'/multipart/'+uid(4),download=base+'/submitted-attachments/'+uid(5)+'/download';
const frontend='https://app.example.test',actor={principalId:uid(6),sessionId:uid(7)},other={principalId:uid(8),sessionId:uid(9)};
const caps={fileLifecycle:true,attachmentTransfer:true,attachmentDownload:true,staffOutputPages:true,staffOutputTransfers:true,releasedOutputPages:true,approvalOutputDownloads:true,attachmentMultipart:true,staffMultipart:true};
const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
const env={...flags,TALAWORKS_STORAGE_RATE_LIMITER:{async limit(){return {success:true};}}};
const auth={authorization:'Bearer fixture-user-token-000000000000',origin:frontend,'cf-connecting-ip':'192.0.2.1'};
const rev={'x-talaworks-draft-revision':'1','x-talaworks-case-revision':'1'};
const binary={'content-type':'application/octet-stream','content-length':'1','x-talaworks-draft-revision':'1'};
const request=(url:string,method='GET',headers:Record<string,string>={},body?:BodyInit,signal?:AbortSignal)=>new Request(url,{method,headers:{...auth,...headers},...(body===undefined?{}:{body,duplex:'half'}),signal} as RequestInit);
const fixture=()=>{
 const cfg={authorityId:uid(100),policy:{storageLimit:1,cleanupLimit:1,leaseMs:300000}};
 let raw=initialAdmissionRecord(cfg,100),proof=true,proofCalls=0;
 const store:AdmissionPersistence={async transaction(work){let next=raw;work({read:()=>raw,write:v=>{next=v;}});raw=next;}};
 const authority=createAdmissionAuthority(cfg,store,()=>100,async()=>{proofCalls++;return proof;});
 return {authority,admission:createStorageEdgeAdmission(authority,()=>100),state:()=>JSON.parse(raw).state,proof:(v:boolean)=>{proof=v;},proofCalls:()=>proofCalls};
};
const answer=()=>new Response(Uint8Array.of(42),{headers:{'content-type':'application/octet-stream','content-disposition':'attachment','x-talaworks-verified-length':'1'}});
test('exact route inventory distinguishes downloads and multipart status from mutations; small JSON stays local',()=>{
 for(const path of [download,base+'/approval-outputs/'+uid(5)+'/download',mp+'/status',staff+'/multipart/'+uid(4)+'/status'])assert.equal(storageRoute(new URL(path).pathname)?.admission,'read');
 for(const prefix of [app,staff]){
  for(const suffix of ['/transfer','/multipart','/multipart/'+uid(4)+'/part','/multipart/'+uid(4)+'/finish','/multipart/'+uid(4)+'/commit'])assert.equal(storageRoute(new URL(prefix+suffix).pathname)?.admission,'write');
 }
 for(const path of [base+'/attachments',base+'/file-commands',base+'/attachment-reservations',app+'/remove',base+'/staff-output-pages'])assert.equal(storageRoute(new URL(path).pathname)?.admission,'local');
 assert.equal(storageRoute(new URL(base+'/cleanup').pathname),undefined);
});
test('shared authority rejects other edge before reading request body; slot held until complete response and settlement', {timeout:10000},async()=>{
 const f=fixture();let enter!:()=>void,release!:()=>void,pulls=0,secondDispatch=0;
 const entered=new Promise<void>(r=>{enter=r;}),hold=new Promise<void>(r=>{release=r;});
 const one=createStorageEdgeDispatcher(frontend,caps,async()=>actor,async(_r,pinned,lease)=>{
  assert.deepEqual(pinned,actor);assert.equal(lease?.phase,'active');assert.equal(lease?.kind,'read');
  return new Response(new ReadableStream<Uint8Array>({async pull(c){enter();await hold;c.enqueue(Uint8Array.of(42));c.close();}}),{headers:{'content-type':'application/octet-stream','content-disposition':'attachment','x-talaworks-verified-length':'1'}});
 },f.admission);
 const two=createStorageEdgeDispatcher(frontend,caps,async()=>other,async(r,_a,lease)=>{secondDispatch++;assert.equal(lease?.kind,'write');assert.deepEqual(new Uint8Array(await r.arrayBuffer()),Uint8Array.of(9));return Response.json({ok:true});},f.admission);
 const pending=one(request(download),env);await entered;
 try{
  const stream=new ReadableStream<Uint8Array>({pull(c){pulls++;c.enqueue(Uint8Array.of(9));c.close();}},{highWaterMark:0});
  const denied=await two(request(app+'/transfer','POST',binary,stream),env);
  assert.equal(denied.status,429);assert.equal(pulls,0);assert.equal(secondDispatch,0);assert.equal(f.proofCalls(),0);
 }finally{release();}
 const first=await pending;assert.equal(first.status,200);assert.deepEqual(new Uint8Array(await first.arrayBuffer()),Uint8Array.of(42));assert.equal(f.state().leases.length,0);
 assert.equal((await two(request(app+'/transfer','POST',binary,Uint8Array.of(9)),env)).status,200);assert.equal(secondDispatch,1);assert.equal(f.proofCalls(),2);
});
test('post-only multipart status gets read lease; local JSON does not claim; reverified session mismatch fails before acquire',async()=>{
 const f=fixture();let checks=0,seen:string[]=[];
 const run=createStorageEdgeDispatcher(frontend,caps,async()=>{checks++;return actor;},async(_r,_a,l)=>{seen.push(l?.kind??'local');return Response.json({ok:true});},f.admission);
 assert.equal((await run(request(mp+'/status','POST',rev),env)).status,200);
 assert.equal((await run(request(base+'/attachments'),env)).status,200);
 assert.deepEqual(seen,['read','local']);assert.equal(checks,5);
 let count=0;const drift=createStorageEdgeDispatcher(frontend,caps,async()=>++count===1?actor:{...actor,sessionId:uid(99)},async()=>{throw Error('unexpected dispatch');},f.admission);
 assert.equal((await drift(request(download),env)).status,503);assert.equal(f.state().leases.length,0);
});
test('uncertain application status or denied independent settlement quarantines; no successful payload leaks',async()=>{
 for(const mode of ['error','proof','length']){
  const f=fixture();if(mode==='proof')f.proof(false);
  let calls=0;const run=createStorageEdgeDispatcher(frontend,caps,async()=>actor,async()=>{
   calls++;return mode==='error'?Response.json({private:'fixture'}, {status:409}):mode==='length'?new Response(Uint8Array.of(42),{headers:{'content-type':'application/octet-stream','content-disposition':'attachment','x-talaworks-verified-length':'2'}}):answer();
  },f.admission);
  const r=await run(request(download),env);assert.equal(r.status,503);assert.deepEqual(await r.json(),{error:'SERVICE_UNAVAILABLE'});assert.equal(f.state().leases[0].phase,'quarantined');
  assert.equal((await run(request(download),env)).status,429);assert.equal(calls,1);
 }
});
test('abort propagates into normalized request but held dispatch retains lease until return, then quarantines', {timeout:10000},async()=>{
 const f=fixture(),controller=new AbortController();let enter!:()=>void,release!:()=>void,observed=false;
 const entered=new Promise<void>(r=>{enter=r;}),hold=new Promise<void>(r=>{release=r;});
 const one=createStorageEdgeDispatcher(frontend,caps,async()=>actor,async(r)=>{
  r.signal.addEventListener('abort',()=>{observed=true;},{once:true});enter();await hold;return answer();
 },f.admission);
 const two=createStorageEdgeDispatcher(frontend,caps,async()=>other,async()=>{throw Error('unexpected dispatch');},f.admission);
 const p=one(request(download,'GET',{},undefined,controller.signal),env);await entered;controller.abort();
 try{assert.equal(observed,true);assert.equal(f.state().leases[0].phase,'active');assert.equal((await two(request(download),env)).status,429);}
 finally{release();}
 assert.equal((await p).status,503);assert.equal(f.state().leases[0].phase,'quarantined');assert.equal(f.proofCalls(),0);
});

test('opt-in exact transfer error requires classification AND separate settlement; malformed or ambiguous errors quarantine',async()=>{
 for(const mode of ['verified','classifier-denied','settlement-denied','wrong-code','extra-field','wrong-status','read','throws','missing-length']){
  const f=fixture();let classifications=0;
  if(mode==='settlement-denied')f.proof(false);
  const admission=createStorageEdgeAdmission(f.authority,()=>100,async(lease,outcome,signal)=>{
   classifications++;assert.equal(lease.kind,'write');assert.equal(lease.phase,'active');assert.equal(signal.aborted,false);
   assert.deepEqual(outcome,{status:409,error:'ATTACHMENT_TRANSFER_UNCONFIRMED'});
   if(mode==='throws')throw Error('evidence unavailable');
   return mode!=='classifier-denied';
  });
  const run=createStorageEdgeDispatcher(frontend,caps,async()=>actor,async()=>{
   const value=mode==='wrong-code'?{error:'REVISION_CONFLICT'}:mode==='extra-field'?{error:'ATTACHMENT_TRANSFER_UNCONFIRMED',private:'fixture'}:{error:'ATTACHMENT_TRANSFER_UNCONFIRMED'};
   return Response.json(value,{status:mode==='wrong-status'?403:409});
  },admission);
  // The edge always supplies actual collected content-length. Exercise the
  // missing-length rejection directly at the adapter as a separate boundary.
  if(mode==='missing-length'){
   await assert.rejects(admission.run('write',actor,async()=>actor,new AbortController().signal,async()=>Response.json({error:'ATTACHMENT_TRANSFER_UNCONFIRMED'},{status:409})));
   assert.equal(classifications,0);assert.equal(f.proofCalls(),0);assert.equal(f.state().leases[0].phase,'quarantined');continue;
  }
  const r=await run(mode==='read'?request(download):request(app+'/transfer','POST',binary,Uint8Array.of(9)),env);
  if(mode==='verified'){
   assert.equal(r.status,409);assert.deepEqual(await r.json(),{error:'ATTACHMENT_TRANSFER_UNCONFIRMED'});
   assert.equal(classifications,1);assert.equal(f.proofCalls(),1);assert.equal(f.state().leases.length,0);
  }else{
   assert.equal(r.status,503);assert.deepEqual(await r.json(),{error:'SERVICE_UNAVAILABLE'});
   assert.equal(f.state().leases[0].phase,'quarantined');
   assert.equal(classifications,['classifier-denied','settlement-denied','throws'].includes(mode)?1:0);
   assert.equal(f.proofCalls(),mode==='settlement-denied'?1:0);
  }
 }
});

test('error parity is bound to exact route and lease kind; canonical response and both proof checks required',async()=>{
 const cases=[
  {url:download,method:'GET',status:403,error:'ATTACHMENT_READ_UNAVAILABLE',eligible:true},
  {url:base+'/approval-outputs/'+uid(5)+'/download',method:'GET',status:403,error:'ATTACHMENT_READ_UNAVAILABLE',eligible:true},
  {url:mp+'/part',method:'POST',status:400,error:'INVALID_REQUEST',eligible:true},
  {url:staff+'/multipart/'+uid(4)+'/part',method:'POST',status:400,error:'INVALID_REQUEST',eligible:true},
  {url:mp+'/status',method:'POST',status:403,error:'ATTACHMENT_READ_UNAVAILABLE',eligible:false},
  {url:mp+'/finish',method:'POST',status:409,error:'ATTACHMENT_TRANSFER_UNCONFIRMED',eligible:false},
  {url:app+'/transfer',method:'POST',status:400,error:'INVALID_REQUEST',eligible:false},
  {url:mp+'/part',method:'POST',status:409,error:'REVISION_CONFLICT',eligible:false}
 ] as const;
 for(const c of cases){
  const f=fixture();let classified=0;
  const admission=createStorageEdgeAdmission(f.authority,()=>100,async(lease,outcome,signal,scope)=>{
   classified++;assert.deepEqual(scope,{path:new URL(c.url).pathname,method:c.method});assert.ok(Object.isFrozen(scope));assert.equal(lease.kind,storageRoute(scope.path)?.admission);assert.deepEqual(outcome,{status:c.status,error:c.error});return !signal.aborted;
  });
  const run=createStorageEdgeDispatcher(frontend,caps,async()=>actor,async()=>Response.json({error:c.error},{status:c.status}),admission);
  const part=c.url.endsWith('/part'),transfer=c.url.endsWith('/transfer');
  const headers=part?{...binary,...rev,'x-talaworks-part-number':'1','x-talaworks-part-offset':'0'}:transfer?binary:c.method==='POST'?rev:{};
  const r=await run(request(c.url,c.method,headers,part||transfer?Uint8Array.of(9):undefined),env);
  assert.equal(r.status,c.eligible?c.status:503,c.url);assert.deepEqual(await r.json(),{error:c.eligible?c.error:'SERVICE_UNAVAILABLE'});
  assert.equal(classified,c.eligible?1:0);assert.equal(f.proofCalls(),c.eligible?1:0);assert.equal(f.state().leases.length,c.eligible?0:1);
 }
});
test('canonical classifier rejects duplicate keys, overlength and absent scope; cancellation invalidates approved classification',async()=>{
 for(const mode of ['duplicate','oversize','no-scope','abort']){
  const f=fixture(),controller=new AbortController();let classified=0;
  const admission=createStorageEdgeAdmission(f.authority,()=>100,async()=>{classified++;controller.abort();return true;});
  const raw=mode==='duplicate'?'{"error":"INVALID_REQUEST","error":"INVALID_REQUEST"}':mode==='oversize'?' '.repeat(97):'{"error":"INVALID_REQUEST"}';
  await assert.rejects(admission.run('write',actor,async()=>actor,controller.signal,async()=>new Response(raw,{status:400,headers:{'content-type':'application/json','content-length':String(raw.length)}}),mode==='no-scope'?undefined:{path:new URL(mp+'/part').pathname,method:'POST'}));
  assert.equal(classified,mode==='abort'?1:0);assert.equal(f.proofCalls(),0);assert.equal(f.state().leases[0].phase,'quarantined');
 }
});
