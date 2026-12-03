import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import type {AddressInfo} from 'node:net';
import {createApp} from '../src/http/app.ts';
import {createAttachmentService,type AttachmentService} from '../src/http/attachment-service.ts';
import {prepareAttachmentRuntime} from '../src/storage/attachment-runtime.ts';
import type {OnlineConfig} from '../src/http/gateway.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
import type {PrivateObjectStore} from '../src/storage/private-object-store.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submission=uid(1),attachment=uid(2),draft=uid(3),reservation=uid(4),principal=uid(5),session=uid(6);
const token='fixture-access-token-0000000',basePath='/api/v1/data-submissions/'+submission;
const config:OnlineConfig={url:'https://example.invalid',publishableKey:'sb_publishable_fixture',allowedOrigin:'https://frontend.invalid',groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true};
function fixture(){
 const calls:string[]=[];
 const service:AttachmentService={async reserve(){calls.push('applicant-reserve');throw Error('unexpected');},async transfer(){calls.push('applicant-transfer');throw Error('unexpected');}};
 const provider:typeof fetch=async(input,init)=>{
  const u=new URL(String(input));assert.equal(u.origin,'https://example.invalid');
  assert.equal(new Headers(init?.headers).get('authorization'),'Bearer '+token);
  calls.push(u.pathname);
  if(u.pathname==='/auth/v1/user')return Response.json({id:principal,email:'test@example.invalid',email_confirmed_at:'2026-01-01'});
  if(u.pathname==='/rest/v1/rpc/tw_c2_session')return Response.json({principal:{principalId:principal},session:{principalId:principal,sessionId:session,authMethod:'native_tala'},identities:[{principalId:principal}]});
  throw Error('Unexpected fixture call');
 };
 const full:AttachmentService={...service,async outputManagement(verify,id,command){assert.deepEqual(await verify(),{principalId:principal,sessionId:session});assert.equal(id,submission);calls.push('management');return {submissionId:id,command:command??null};},async outputList(verify,id){assert.deepEqual(await verify(),{principalId:principal,sessionId:session});calls.push('list');return {submissionId:id,items:[]};},async outputDownload(verify,id,a,res){assert.deepEqual(await verify(),{principalId:principal,sessionId:session});assert.equal(id,submission);assert.equal(a,attachment);calls.push('download');res.writeHead(200,{'content-type':'application/octet-stream','content-disposition':'attachment','cache-control':'private, no-store'});res.end('fixture');}};
 return {calls,service,full,provider};
}
async function withApp(c:OnlineConfig,s:AttachmentService|undefined,provider:typeof fetch,work:(request:(path:string,init?:RequestInit)=>Promise<Response>)=>Promise<void>){
 const app=createApp(c,provider,s);app.listen(0,'127.0.0.1');await once(app,'listening');
 const base='http://127.0.0.1:'+(app.address() as AddressInfo).port;
 try{await work((path,init)=>{const headers=new Headers({authorization:'Bearer '+token});new Headers(init?.headers).forEach((v,k)=>headers.set(k,v));return fetch(base+path,{...init,headers,signal:AbortSignal.timeout(5000)});});}
 finally{app.closeAllConnections();await new Promise<void>(resolve=>app.close(()=>resolve()));}
}
const post=(data:unknown):RequestInit=>({method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(data)});
async function status(r:Response,expected:number,code:string){assert.equal(r.status,expected);assert.equal(r.headers.get('cache-control'),'no-store');assert.deepEqual(await r.json(),{error:code});}
async function capabilities(request:(path:string)=>Promise<Response>){const r=await request('/api/v1/capabilities');assert.equal(r.status,200);return (await r.json()).capabilities;}
test('disabled output capabilities and HTTP operations agree even when applicant transfer exists',async()=>{
 const f=fixture();
 for(const svc of [undefined,f.service,{...f.service,outputList:f.full.outputList},{...f.service,outputDownload:f.full.outputDownload}]){
  await withApp(config,svc,f.provider,async request=>{
   const c=await capabilities(request);assert.equal(c.approvalOutputManagement,false);assert.equal(c.approvalOutputDownloads,false);
   for(const path of ['/approval-outputs','/approval-outputs/'+attachment+'/download','/output-management'])await status(await request(basePath+path),503,'SERVICE_UNAVAILABLE');
   await status(await request(basePath+'/output-management',post({kind:'create',caseRevision:1})),503,'SERVICE_UNAVAILABLE');
   await status(await request('/api/v1/data-submissions/not-an-id/output-management'),503,'SERVICE_UNAVAILABLE');
  });
 }
 assert.ok(f.calls.every(x=>x==='/auth/v1/user'));
});
test('each prerequisite independently disables output discovery and dispatch',async()=>{
 for(const flag of ['groupDirectoryEnabled','groupIntakeSettingsEnabled','dataIntakeEnabled','dataProcessingEnabled','attachmentPlanningEnabled'] as const){
  const f=fixture();
  await withApp({...config,[flag]:false},f.full,f.provider,async request=>{
   const c=await capabilities(request);assert.equal(c.approvalOutputManagement,false);assert.equal(c.approvalOutputDownloads,false);
   await status(await request(basePath+'/output-management',post({kind:'create',caseRevision:1})),503,'SERVICE_UNAVAILABLE');
   await status(await request(basePath+'/approval-outputs/'+attachment+'/download'),503,'SERVICE_UNAVAILABLE');
  });
  assert.ok(f.calls.every(x=>x==='/auth/v1/user'));
 }
});
test('management and released downloads remain independent of separately gated staff transfer',async()=>{
 const f=fixture();
 await withApp(config,{...f.service,outputManagement:f.full.outputManagement},f.provider,async request=>{
  const c=await capabilities(request);assert.equal(c.approvalOutputManagement,true);assert.equal(c.approvalOutputDownloads,false);
  const r=await request(basePath+'/output-management',post({kind:'create',caseRevision:1}));assert.equal(r.status,200);assert.deepEqual(await r.json(),{submissionId:submission,command:{kind:'create',caseRevision:1}});
  await status(await request(basePath+'/approval-outputs'),503,'SERVICE_UNAVAILABLE');
  await status(await request(basePath+'/output-management',post({kind:'create',caseRevision:1,filename:'private.txt'})),400,'INVALID_REQUEST');
  await status(await request(basePath+'/output-management',post({kind:'reserve',draftId:draft})),400,'INVALID_REQUEST');
  await status(await request(basePath+'/output-management/'+draft+'/download'),405,'METHOD_NOT_ALLOWED');
  for(const path of ['/output-reservations','/output-reservations/'+reservation+'/transfer','/output-management/'+draft+'/reservations'])await status(await request(basePath+path,post({})),503,'SERVICE_UNAVAILABLE');
 });
 assert.equal(f.calls.filter(x=>x==='management').length,1);
 assert.equal(f.calls.some(x=>x.startsWith('applicant-')),false);
});
test('released download routes require both operations and reject wrong method, identity or origin',async()=>{
 const f=fixture();
 await withApp(config,{...f.service,outputList:f.full.outputList,outputDownload:f.full.outputDownload},f.provider,async request=>{
  const c=await capabilities(request);assert.equal(c.approvalOutputManagement,false);assert.equal(c.approvalOutputDownloads,true);
  await status(await request(basePath+'/output-management'),503,'SERVICE_UNAVAILABLE');
  const list=await request(basePath+'/approval-outputs');assert.deepEqual(await list.json(),{submissionId:submission,items:[]});
  await status(await request(basePath+'/approval-outputs',post({})),405,'METHOD_NOT_ALLOWED');
  await status(await request(basePath+'/approval-outputs/not-an-id/download'),400,'INVALID_ID');
  await status(await request(basePath+'/approval-outputs/'+attachment+'/download',{headers:{authorization:''}}),401,'SIGN_IN_REQUIRED');
  await status(await request(basePath+'/approval-outputs/'+attachment+'/download',{headers:{origin:'https://other.invalid'}}),403,'ACCESS_DENIED');
  const r=await request(basePath+'/approval-outputs/'+attachment+'/download');assert.equal(r.status,200);assert.equal(await r.text(),'fixture');
 });
 assert.equal(f.calls.filter(x=>x==='download').length,1);assert.equal(f.calls.filter(x=>x==='list').length,1);
});
test('runtime default and unconfigured service do not construct output handlers or contact dependencies',async()=>{
 const f=fixture();const pool:TransferPool={async connect(){throw Error('unexpected database access');}};
 const store:PrivateObjectStore={destinationId:uid(7),async put(){throw Error('unexpected write');},reader(){throw Error('unexpected read');}};
 const stores=new Map([[store.destinationId,store]]);
 const service=createAttachmentService(pool,stores);
 assert.equal(service.outputManagement,undefined);assert.equal(service.outputList,undefined);assert.equal(service.outputDownload,undefined);
 assert.throws(()=>createAttachmentService(pool,stores,false,undefined,{management:true,downloads:false}),/OUTPUT_RUNTIME_UNAVAILABLE/);
 assert.equal(await prepareAttachmentRuntime({},()=>{throw Error('unexpected pool');},f.provider),null);
 assert.equal(f.calls.length,0);
});

test('staff upload routes require paged staff service and both transfer methods',async()=>{
 const f=fixture(),path=basePath+'/output-drafts/'+draft+'/output-reservations';
 const input={expectedRevision:1,slotId:uid(8),idempotencyKey:uid(9),bytes:10,mime:'application/pdf',sha256:'a'.repeat(64)};
 const reservationDto={submissionId:submission,draftId:draft,reservationId:reservation,slotId:input.slotId,bytes:10,mime:input.mime,expiresAt:Date.now()+60000};
 const receiptDto={submissionId:submission,draftId:draft,attachmentId:attachment,slotId:input.slotId,bytes:10,mime:input.mime,revision:2};
 let reservationResult:unknown=reservationDto,receiptResult:unknown=receiptDto;
 const svc:AttachmentService={...f.service,async staffOutputPage(){throw Error('unexpected page');},async staffOutputCommand(){throw Error('unexpected command');},
  async reserveOutput(verify,s,d,b){assert.deepEqual(await verify(),{principalId:principal,sessionId:session});assert.equal(s,submission);assert.equal(d,draft);assert.deepEqual(b,input);f.calls.push('staff-reserve');return reservationResult;},
  async transferOutput(verify,s,d,r,req){assert.deepEqual(await verify(),{principalId:principal,sessionId:session});assert.equal(s,submission);assert.equal(d,draft);assert.equal(r,reservation);let length=0;for await(const chunk of req)length+=Buffer.byteLength(chunk);assert.equal(length,10);f.calls.push('staff-transfer');return receiptResult;}
 };
 for(const disabled of [f.service,{...svc,staffOutputPage:undefined},{...svc,transferOutput:undefined}]){
  await withApp(config,disabled,f.provider,async request=>{
   assert.equal((await capabilities(request)).staffOutputTransfers,false);
   await status(await request(path,post(input)),503,'SERVICE_UNAVAILABLE');
  });
 }
 assert.equal(f.calls.some(x=>x.startsWith('staff-')),false);
 await withApp(config,svc,f.provider,async request=>{
  assert.equal((await capabilities(request)).staffOutputTransfers,true);
  await status(await request(path),405,'METHOD_NOT_ALLOWED');
  await status(await request(path,post({...input,filename:'private.pdf'})),400,'INVALID_REQUEST');
  await status(await request(path+'?x=1',post(input)),400,'INVALID_REQUEST');
  await status(await request(path+'/'+reservation+'/transfer',post({})),400,'INVALID_REQUEST');
  const reserved=await request(path,post(input));assert.equal(reserved.status,201);assert.deepEqual(await reserved.json(),reservationDto);
  const binary:RequestInit={method:'POST',headers:{'content-type':'application/octet-stream','x-talaworks-draft-revision':'1'},body:new Uint8Array(10)};
  const committed=await request(path+'/'+reservation+'/transfer',binary);assert.equal(committed.status,200);assert.deepEqual(await committed.json(),receiptDto);
  reservationResult={...reservationDto,objectId:uid(10)};
  await status(await request(path,post(input)),503,'SERVICE_UNAVAILABLE');
  receiptResult={...receiptDto,generation:'private-generation'};
  await status(await request(path+'/'+reservation+'/transfer',binary),503,'SERVICE_UNAVAILABLE');
  receiptResult={...receiptDto,revision:3};
  await status(await request(path+'/'+reservation+'/transfer',binary),503,'SERVICE_UNAVAILABLE');
 });
 assert.equal(f.calls.some(x=>x.startsWith('applicant-')),false);
});
