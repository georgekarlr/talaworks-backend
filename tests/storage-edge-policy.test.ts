import test from 'node:test';
import assert from 'node:assert/strict';
import {createStorageEdgeDispatcher} from '../src/workers/storage-edge-policy.ts';
import {storageRoute} from '../src/workers/storage-routes.ts';
import {planStorageBody,normalizeStorageRequest} from '../src/workers/storage-request.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const base='https://talaworks-api.ceintelly.com/api/v1/data-submissions/'+uid(1),transfer=base+'/attachment-reservations/'+uid(2)+'/transfer',mp=base+'/attachment-reservations/'+uid(2)+'/multipart/'+uid(3),staff=base+'/output-drafts/'+uid(4)+'/output-reservations/'+uid(2)+'/multipart';
const frontend='https://app.example.test',actor={principalId:uid(5),sessionId:uid(6)};
const caps={fileLifecycle:true,attachmentTransfer:true,attachmentDownload:true,staffOutputPages:true,staffOutputTransfers:true,releasedOutputPages:true,approvalOutputDownloads:true,attachmentMultipart:true,staffMultipart:false};
const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
const auth={authorization:'Bearer fixture-user-token-000000000000',origin:frontend,'cf-connecting-ip':'192.0.2.1'};
function fixture(patch:Record<string,unknown>={},c=caps){
 let verified=0,limited=0,dispatched=0,hold:Promise<void>|undefined;
 const env={...flags,TALAWORKS_STORAGE_RATE_LIMITER:{async limit(a:unknown){assert.deepEqual(a,{key:'storage:192.0.2.1'});limited++;return {success:true};}},...patch};
 const run=createStorageEdgeDispatcher(frontend,c,async()=>{verified++;return actor;},async r=>{
  dispatched++;if(hold)await hold;
  return Response.json({method:r.method,search:new URL(r.url).search,length:r.headers.get('content-length'),bytes:Array.from(new Uint8Array(await r.arrayBuffer())),revision:r.headers.get('x-talaworks-draft-revision'),foreign:r.headers.get('x-private')},{headers:{'set-cookie':'private=1'}});
 });
 return {run:(r:Request)=>run(r,env),counts:()=>[limited,verified,dispatched],hold:(p:Promise<void>)=>{hold=p;}};
}
const req=(url:string,method='GET',headers:Record<string,string>={},body?:Uint8Array|string)=>new Request(url,{method,headers:{...auth,...headers},...(body===undefined?{}:{body})});
test('exact route gates, methods, pagination and CORS reject before limiter or actor calls',async()=>{
 const f=fixture();
 for(const [r,status] of [
  [req(base+'/draft-attachment-pages?revision=7&limit=101'),400],
  [req(base+'/submitted-attachment-pages?limit=1&limit=2'),400],
  [req(base+'/staff-output-pages?caseRevision=1&after='+uid(2)+'&limit=1'),400],
  [req(base+'/attachments?unexpected=1'),400],
  [req(base+'/approval-outputs'),503],
  [req(staff,'POST'),503],
  [req(transfer,'GET'),405],
  [req(base+'/attachments','GET',{origin:'https://foreign.invalid'}),403],
  [req(transfer,'OPTIONS',{'access-control-request-method':'POST','access-control-request-headers':'authorization,x-talaworks-part-offset'}),403]
 ] as const)assert.equal((await f.run(r)).status,status,r.url);
 const pre=await f.run(req(mp+'/part','OPTIONS',{'access-control-request-method':'POST','access-control-request-headers':'authorization,content-type,x-talaworks-draft-revision,x-talaworks-case-revision,x-talaworks-part-number,x-talaworks-part-offset'}));
 assert.equal(pre.status,204);assert.equal(pre.headers.get('access-control-allow-origin'),frontend);assert.deepEqual(f.counts(),[0,0,0]);
 for(const patch of [{TALAWORKS_WORKER_STORAGE_ROUTES_REVIEWED:'false'},{TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED:'false'},{TALAWORKS_WORKER_PROBE_REVIEWED:'true'},{TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:'true'}]){
  const g=fixture(patch);assert.equal((await g.run(req(base+'/attachments'))).status,503);assert.deepEqual(g.counts(),[0,0,0]);
 }
});
test('strict binary and multipart headers reject malformed lengths, revisions and encodings',async()=>{
 const f=fixture(),body=new Uint8Array([1,2,3]),good={'content-type':'application/octet-stream','content-length':'3','x-talaworks-draft-revision':'1'};
 for(const patch of [{'content-length':'10485761'},{'content-length':'03'},{'x-talaworks-draft-revision':'0'},{'content-type':'text/plain'},{'content-encoding':'gzip'},{'transfer-encoding':'chunked'},{'x-talaworks-part-number':'1'}]){
  const r=await f.run(req(transfer,'POST',{...good,...patch},body));assert.ok([400,413,415].includes(r.status));
 }
 assert.deepEqual(f.counts(),[0,0,0]);
 const wrong=await f.run(req(mp+'/part','POST',{...good,'x-talaworks-case-revision':'2','x-talaworks-part-number':'1','x-talaworks-part-offset':'0'},body));assert.equal(wrong.status,400);
 const over=await f.run(req(mp+'/part','POST',{...good,'x-talaworks-case-revision':'1','x-talaworks-part-number':'1','x-talaworks-part-offset':'10485759'},body));assert.equal(over.status,400);
 const mismatch=await f.run(req(transfer,'POST',{...good,'content-length':'4'},body));assert.equal(mismatch.status,400);assert.deepEqual(f.counts(),[1,1,0]);
});
test('normalization retains exact bytes and pagination, discards unrelated headers and cookies',async()=>{
 const f=fixture(),headers={'content-type':'application/octet-stream','content-length':'3','x-talaworks-draft-revision':'7','x-private':'secret'};
 const b=await f.run(req(transfer,'POST',headers,new Uint8Array([1,2,3])));assert.equal(b.status,200);assert.equal(b.headers.get('cache-control'),'no-store');assert.equal(b.headers.get('set-cookie'),null);
 assert.deepEqual(await b.json(),{method:'POST',search:'',length:'3',bytes:[1,2,3],revision:'7',foreign:null});
 const p=await f.run(req(base+'/draft-attachment-pages?revision=7&limit=1'));assert.equal((await p.json()).search,'?revision=7&limit=1');
 const e=await f.run(req(mp+'/commit','POST',{'x-talaworks-draft-revision':'7','x-talaworks-case-revision':'7'}));assert.equal(e.status,200);assert.equal((await e.json()).length,'0');
 const j=await f.run(req(base+'/file-commands','POST',{'content-type':'application/json'},'{}'));assert.equal(j.status,200);assert.equal((await j.json()).length,'2');
 const chunked=await f.run(req(base+'/file-commands','POST',{'content-type':'application/json','transfer-encoding':'chunked'},'{}'));assert.equal(chunked.status,200);assert.equal((await chunked.json()).length,'2');
 const conflict=await f.run(req(base+'/file-commands','POST',{'content-type':'application/json','transfer-encoding':'chunked','content-length':'2'},'{}'));assert.equal(conflict.status,400);
});
test('rate limit and actor admission happen before body buffering; shared local guard prevents concurrent binary work',async()=>{
 const blocked=fixture({TALAWORKS_STORAGE_RATE_LIMITER:undefined}),limited=fixture({TALAWORKS_STORAGE_RATE_LIMITER:{async limit(){return {success:false};}}});
 assert.equal((await blocked.run(req(base+'/attachments'))).status,503);assert.equal((await limited.run(req(base+'/attachments'))).status,429);
 assert.deepEqual(blocked.counts(),[0,0,0]);assert.deepEqual(limited.counts(),[0,0,0]);
 const f=fixture(),h={'content-type':'application/octet-stream','content-length':'1','x-talaworks-draft-revision':'1'};
 let release!:()=>void;f.hold(new Promise<void>(r=>{release=r;}));
 const first=f.run(req(transfer,'POST',h,new Uint8Array([1])));
 while(f.counts()[2]===0)await new Promise(r=>setImmediate(r));
 assert.equal((await f.run(req(mp+'/commit','POST',{'x-talaworks-case-revision':'1','x-talaworks-draft-revision':'1'}))).status,429);
 release();assert.equal((await first).status,200);
});
test('bounded read aborts stalled body and never forwards a partial request',async()=>{
 const stream=new ReadableStream<Uint8Array>({pull(){return new Promise(()=>{});}});
 const r=new Request(transfer,{method:'POST',headers:{...auth,'content-type':'application/octet-stream','content-length':'1','x-talaworks-draft-revision':'1'},body:stream,duplex:'half'} as RequestInit);
 const plan=planStorageBody(r,storageRoute(new URL(transfer).pathname)!);
 const c=new AbortController();const result=normalizeStorageRequest(r,plan,c.signal);c.abort();await assert.rejects(result);
});
test('download bridge reconstructs fixed length and hides internal verified length; refuses mismatched bodies',async()=>{
 const url=base+'/submitted-attachments/'+uid(7)+'/download';
 for(const [declared,body,status] of [['3',new Uint8Array([1,2,3]),200],['4',new Uint8Array([1,2,3]),503],['2',new Uint8Array([1,2,3]),503],[null,new Uint8Array([1,2,3]),503],['10485761',new Uint8Array([1]),503]] as const){
  const run=createStorageEdgeDispatcher(frontend,caps,async()=>actor,async()=>new Response(body,{headers:{'content-type':'application/octet-stream','content-disposition':'attachment',...(declared===null?{}:{'x-talaworks-verified-length':declared})}}));
  const r=await run(req(url),{...flags,TALAWORKS_STORAGE_RATE_LIMITER:{async limit(){return {success:true};}}});
  assert.equal(r.status,status);assert.equal(r.headers.get('x-talaworks-verified-length'),null);
  if(status===200){assert.equal(r.headers.get('content-length'),'3');assert.equal(r.headers.get('cache-control'),'private, no-store');assert.deepEqual(new Uint8Array(await r.arrayBuffer()),body);}
 }
});
test('edge binds verified actor, strips injected internal admission, bounds JSON response',async()=>{
 const {STORAGE_ADMISSION_HEADER}=await import('../src/workers/storage-bridge-admission.ts');
 const env={...flags,TALAWORKS_STORAGE_RATE_LIMITER:{async limit(){return {success:true};}}};
 const run=createStorageEdgeDispatcher(frontend,caps,async()=>actor,async(r,pinned)=>{
  assert.deepEqual(pinned,actor);assert.equal(r.headers.get(STORAGE_ADMISSION_HEADER),null);
  return Response.json({large:'x'.repeat(256*1024)});
 });
 assert.equal((await run(req(base+'/attachments','GET',{[STORAGE_ADMISSION_HEADER]:uid(99)}),env)).status,503);
});
test('bridge admission tickets are single-use, method/path/token bound, expiring and bounded',async()=>{
 const {createStorageBridgeAdmission,STORAGE_ADMISSION_HEADER}=await import('../src/workers/storage-bridge-admission.ts');
 let now=100;const a=createStorageBridgeAdmission(()=>now);
 // Explicit regression: a UUID missing its fourth group must not be accepted.
 assert.throws(()=>a.issue(req(base+'/attachments'),{...actor,principalId:'10000000-0000-4000-000000000005'}));
 assert.throws(()=>a.issue(req(base+'/attachments'),{...actor,sessionId:'10000000-0000-4000-000000000006'}));
 const token=auth.authorization.slice(7),r=req(base+'/attachments'),revoke=a.issue(r,actor);
 const node={headers:{[STORAGE_ADMISSION_HEADER]:r.headers.get(STORAGE_ADMISSION_HEADER)!},url:new URL(r.url).pathname,method:'GET'};
 assert.deepEqual(a.consume(node,token),actor);assert.throws(()=>a.consume(node,token));revoke();
 const absolute=req(base+'/attachments');const revokeAbsolute=a.issue(absolute,actor);assert.deepEqual(a.consume({...node,url:absolute.url,headers:{[STORAGE_ADMISSION_HEADER]:absolute.headers.get(STORAGE_ADMISSION_HEADER)!}},token),actor);revokeAbsolute();
 const foreign=req(base+'/attachments');const revokeForeign=a.issue(foreign,actor);assert.throws(()=>a.consume({...node,url:'https://foreign.invalid'+node.url,headers:{[STORAGE_ADMISSION_HEADER]:foreign.headers.get(STORAGE_ADMISSION_HEADER)!}},token));revokeForeign();
 for(const mismatch of ['method','url','token','expiry','revoke']){
  const q=req(base+'/attachments'),revoke=a.issue(q,actor),n={...node,headers:{[STORAGE_ADMISSION_HEADER]:q.headers.get(STORAGE_ADMISSION_HEADER)!}};
  if(mismatch==='method')n.method='POST';if(mismatch==='url')n.url+='?x=1';if(mismatch==='expiry')now+=10000;if(mismatch==='revoke')revoke();
  assert.throws(()=>a.consume(n,mismatch==='token'?token+'x':token));revoke();
 }
 const releases=Array.from({length:8},()=>a.issue(req(base+'/attachments'),actor));
 assert.throws(()=>a.issue(req(base+'/attachments'),actor));releases.forEach(fn=>fn());
 a.issue(req(base+'/attachments'),actor)();
});
test('response deadline rejects stalled bridge body and cancels reader',async()=>{
 const {collectStorageResponse}=await import('../src/workers/storage-response.ts');
 let cancelled=false;const stream=new ReadableStream<Uint8Array>({pull(){return new Promise(()=>{});},cancel(){cancelled=true;}});
 const c=new AbortController(),result=collectStorageResponse(new Response(stream),3,3,c.signal);
 c.abort();await assert.rejects(result);assert.equal(cancelled,true);
});
test('candidate capability projection never advertises legacy fallback or disabled storage gates',async()=>{
 const {projectWorkerCapabilities}=await import('../src/workers/candidate-api-dispatch.ts');
 const keys=['acceptedInvitationFlow','organizationProfileEditing','organizationOwnershipTransfer','organizationMultiGroupAssignment','groupInvitationAcceptance','groupDirectory','groupIntakeSettings','dataIntake','dataProcessing','attachmentPlanning','attachmentDownload','fileLifecycle','attachmentPages','draftAttachmentPages','approvalOutputManagement','staffOutputPages','staffOutputTransfers','attachmentMultipart','staffOutputMultipart','approvalOutputDownloads','releasedOutputPages','attachmentTransfer'];
 const base={contractVersion:'2026-11-30.v1',capabilities:Object.fromEntries(keys.map((k,i)=>[k,i===0||i>=5&&i<=9]))};
 const env={...flags,TALAWORKS_STORAGE_RATE_LIMITER:{async limit(){return {success:true};}}};
 const all=projectWorkerCapabilities(base,env,{...caps,staffMultipart:true}).capabilities;
 const optional={receiptLookup:true,applicantPages:true,receivedPages:true,repeatStatus:true};
 const reviewed={...env,TALAWORKS_WORKER_RECEIPT_LOOKUP_REVIEWED:'true',TALAWORKS_WORKER_APPLICANT_PAGES_REVIEWED:'true',
  TALAWORKS_WORKER_RECEIVED_PAGES_REVIEWED:'true',TALAWORKS_WORKER_REPEAT_STATUS_REVIEWED:'true'};
 const current={...base,capabilities:{...base.capabilities,...optional,approvalRulePublication:false}};
 const project=(patch:Record<string,string>)=>projectWorkerCapabilities(current,{...reviewed,...patch},caps).capabilities;
 const retained=project({});
 assert.equal(retained.approvalRulePublication,false);
 for(const key of Object.keys(optional)){
  assert.equal(retained[key as keyof typeof retained],true);
  assert.ok(!(key in projectWorkerCapabilities(current,env,caps).capabilities));
  assert.ok(!(key in projectWorkerCapabilities(base,reviewed,caps).capabilities));
 }
 const limited=project({TALAWORKS_WORKER_APPLICANT_PAGES_REVIEWED:'false'});
 assert.ok(!('applicantPages' in limited)&&!('repeatStatus' in limited));
 assert.equal(limited.receivedPages,true);
 assert.equal(all.staffOutputMultipart,true);assert.equal(all.releasedOutputPages,true);assert.equal(all.approvalOutputDownloads,false);assert.equal(all.approvalOutputManagement,false);
 for(const patch of [{TALAWORKS_WORKER_STORAGE_ROUTES_REVIEWED:'false'},{TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'false'},{TALAWORKS_STORAGE_RATE_LIMITER:undefined},{TALAWORKS_WORKER_PROBE_REVIEWED:'true'},{TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:'true'}]){
  const c=projectWorkerCapabilities(base,{...env,...patch},caps).capabilities;
  for(const k of keys.slice(10))assert.equal(c[k as keyof typeof c],false,k);
 }
 assert.equal(projectWorkerCapabilities(base,env,{...caps,approvalOutputDownloads:false}).capabilities.releasedOutputPages,false);
 assert.throws(()=>projectWorkerCapabilities({...base,capabilities:{...base.capabilities,attachmentTransfer:true}},env,caps));
 assert.throws(()=>projectWorkerCapabilities({...base,capabilities:{...base.capabilities,privateKey:'fixture'}},env,caps));
});
test('eight-request ceiling includes pending verification and releases slots on settlement',async()=>{
 const env={...flags,TALAWORKS_STORAGE_RATE_LIMITER:{async limit(){return {success:true};}}};
 let release!:()=>void,entered=0,dispatched=0;
 const hold=new Promise<void>(r=>{release=r;});
 const run=createStorageEdgeDispatcher(frontend,caps,async()=>{entered++;await hold;return actor;},async()=>{dispatched++;return Response.json({ok:true});});
 const pending=Array.from({length:8},()=>run(req(base+'/attachments'),env));
 try{
  while(entered<8)await new Promise(r=>setImmediate(r));
  const ninth=await run(req(base+'/attachments'),env);
  assert.equal(ninth.status,429);assert.deepEqual(await ninth.json(),{error:'TRY_AGAIN_LATER'});assert.equal(entered,8);assert.equal(dispatched,0);
 }finally{release();for(const response of await Promise.all(pending))assert.equal(response.status,200);}
 assert.equal((await run(req(base+'/attachments'),env)).status,200);assert.equal(dispatched,9);
});
