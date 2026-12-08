import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {createHash} from 'node:crypto';
import type {AddressInfo} from 'node:net';
import {createApp} from '../src/http/app.ts';
import type {OnlineConfig} from '../src/http/gateway.ts';
import type {AttachmentService} from '../src/http/attachment-service.ts';
import type {MultipartServiceFactory} from '../src/http/multipart.ts';
import {planMultipart,type MultipartProgress} from '../src/storage/multipart-contract.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submission=uid(1),reservation=uid(2),sessionId=uid(3),principal=uid(4),session=uid(5),draft=uid(6);
const token='fixture-access-token-0000000',base='/api/v1/data-submissions/'+submission;
const route=base+'/attachment-reservations/'+reservation+'/multipart';
const staff=base+'/output-drafts/'+draft+'/output-reservations/'+reservation+'/multipart';
const config:OnlineConfig={url:'https://example.invalid',publishableKey:'sb_publishable_fixture',allowedOrigin:'https://frontend.invalid',groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true,multipartHttpEnabled:true};
const revisions={'x-talaworks-case-revision':'1','x-talaworks-draft-revision':'1'};
const geometry=planMultipart(5000001);
const uploading:MultipartProgress={...geometry,sessionId,state:'uploading',confirmedParts:0,confirmedBytes:0,pendingPart:null};
const finished:MultipartProgress={...geometry,sessionId,state:'finalize_pending',confirmedParts:2,confirmedBytes:geometry.bytes,pendingPart:null};
function fixture(leak=false){
 const calls:string[]=[];
 const auth:typeof fetch=async(input)=>{
  const path=new URL(String(input)).pathname;
  if(path==='/auth/v1/user')return Response.json({id:principal,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01'});
  if(path==='/rest/v1/rpc/tw_c2_session')return Response.json({principal:{principalId:principal},session:{principalId:principal,sessionId:session,authMethod:'native_tala'},identities:[{principalId:principal}]});
  throw Error('unexpected auth call');
 };
 const attachment:AttachmentService={async reserve(){throw Error();},async transfer(){throw Error();},async fileLifecycle(){throw Error();}};
 const factory:MultipartServiceFactory=verify=>{
  async function check(action:string){assert.deepEqual(await verify(),{principalId:principal,sessionId:session});calls.push(action);}
  return {
   async begin(){await check('begin');return leak?{...uploading,providerId:'hidden'}:uploading;},
   async status(){await check('status');return uploading;},
   async uploadPart(_scope,sid,intent,bytes){await check('part');assert.equal(sid,sessionId);assert.equal(bytes.length,geometry.partBytes);assert.equal(intent.sha1,createHash('sha1').update(bytes).digest('hex'));assert.equal(intent.sha256,createHash('sha256').update(bytes).digest('hex'));return {...uploading,confirmedParts:1,confirmedBytes:geometry.partBytes};},
   async finish(){await check('finish');return {progress:finished,providerFinished:true as const};},
   async commit(scope){await check('commit');return {attachmentId:uid(7),submissionId:scope.submissionId,slotId:uid(8),revision:scope.revision+1,bytes:geometry.bytes,mime:'application/pdf' as const,...(scope.draftId?{draftId:scope.draftId}:{})};}
  };
 };
 return {calls,auth,attachment,factory};
}
async function withApp(f:ReturnType<typeof fixture>,c:OnlineConfig,work:(request:(path:string,init?:RequestInit)=>Promise<Response>)=>Promise<void>,attachment=f.attachment,factory:MultipartServiceFactory|null=f.factory){
 const app=createApp(c,f.auth,attachment,factory??undefined);app.listen(0,'127.0.0.1');await once(app,'listening');
 const origin='http://127.0.0.1:'+(app.address() as AddressInfo).port;
 try{await work((path,init={})=>{const h=new Headers({authorization:'Bearer '+token,...revisions});new Headers(init.headers).forEach((v,k)=>h.set(k,v));return fetch(origin+path,{method:'POST',...init,headers:h,signal:AbortSignal.timeout(5000)});});}
 finally{app.closeAllConnections();await new Promise<void>(resolve=>app.close(()=>resolve()));}
}
async function denied(r:Response,status:number,code:string){assert.equal(r.status,status);assert.deepEqual(await r.json(),{error:code});}
test('disabled multipart routes do not dispatch; invalid methods, scope and revisions rejected',async()=>{
 const f=fixture();
 await withApp(f,{...config,multipartHttpEnabled:false},async request=>{await denied(await request(route),503,'SERVICE_UNAVAILABLE');});
 await withApp(f,config,async request=>{
  await denied(await request(staff),503,'SERVICE_UNAVAILABLE');
  await denied(await request(route,{method:'GET'}),405,'METHOD_NOT_ALLOWED');
  await denied(await request(route+'?unexpected=1'),400,'INVALID_REQUEST');
  await denied(await request(route,{headers:{'x-talaworks-draft-revision':'2'}}),400,'INVALID_REQUEST');
  await denied(await request(route,{body:'unexpected'}),400,'INVALID_REQUEST');
  await denied(await request(route,{headers:{authorization:'invalid'}}),401,'SIGN_IN_REQUIRED');
  await denied(await request(route,{headers:{origin:'https://foreign.invalid'}}),403,'ACCESS_DENIED');
 });
 assert.deepEqual(f.calls,[]);
});
test('begin, scoped status, binary part, finish and commit expose only safe projections',async()=>{
 const f=fixture();
 await withApp(f,config,async request=>{
  const begin=await request(route);assert.equal(begin.status,200);assert.deepEqual(await begin.json(),uploading);
  assert.deepEqual(await (await request(route+'/'+sessionId+'/status')).json(),uploading);
  const part=await request(route+'/'+sessionId+'/part',{headers:{'content-type':'application/octet-stream','x-talaworks-part-number':'1','x-talaworks-part-offset':'0'},body:Buffer.alloc(geometry.partBytes,9)});
  assert.equal(part.status,200);assert.equal((await part.json()).confirmedParts,1);
  assert.deepEqual(await (await request(route+'/'+sessionId+'/finish')).json(),{progress:finished,uploadFinished:true});
  const commit=await request(route+'/'+sessionId+'/commit');assert.equal(commit.status,200);assert.equal((await commit.json()).revision,2);
 });
 assert.deepEqual(f.calls,['begin','status','status','part','finish','commit']);
});
test('wrong geometry and unexpected private response fields fail closed',async()=>{
 const f=fixture();
 await withApp(f,config,async request=>{
  await denied(await request(route+'/'+sessionId+'/part',{headers:{'content-type':'application/octet-stream','x-talaworks-part-number':'1','x-talaworks-part-offset':'1'},body:Buffer.alloc(1)}),400,'INVALID_REQUEST');
 });
 assert.deepEqual(f.calls,['status']);
 const leak=fixture(true);
 await withApp(leak,config,async request=>{await denied(await request(route),503,'MULTIPART_OUTCOME_UNCONFIRMED');});
});

test('staff multipart requires staff page and transfer interfaces, then binds both revisions and draft scope',async()=>{
 const f=fixture();
 const attachment:AttachmentService={...f.attachment,async staffOutputPage(){throw Error();},async staffOutputCommand(){throw Error();},async reserveOutput(){throw Error();},async transferOutput(){throw Error();}};
 await withApp(f,config,async request=>{
  const r=await request(staff+'/'+sessionId+'/commit',{headers:{'x-talaworks-case-revision':'4','x-talaworks-draft-revision':'2'}});
  assert.equal(r.status,200);
  const receipt=await r.json();assert.equal(receipt.draftId,draft);assert.equal(receipt.submissionId,submission);assert.equal(receipt.revision,3);
 },attachment);
 assert.deepEqual(f.calls,['commit']);
});

test('authenticated capability discovery matches applicant and staff route admission and defaults false',async()=>{
 const f=fixture();
 const full:AttachmentService={...f.attachment,async staffOutputPage(){throw Error();},async staffOutputCommand(){throw Error();},async reserveOutput(){throw Error();},async transferOutput(){throw Error();}};
 for(const [cfg,service,factory,want] of [
  [{...config,multipartHttpEnabled:undefined},full,f.factory,[false,false]],
  [{...config,multipartHttpEnabled:false},full,f.factory,[false,false]],
  [config,full,null,[false,false]],
  [config,{...full,fileLifecycle:undefined},f.factory,[false,false]],
  [{...config,dataProcessingEnabled:false},full,f.factory,[false,false]],
  [config,f.attachment,f.factory,[true,false]],
  [config,full,f.factory,[true,true]]
 ] as const){
  await withApp(f,cfg,async request=>{
   const r=await request('/api/v1/capabilities',{method:'GET'});
   assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');
   const c=(await r.json()).capabilities;assert.deepEqual([c.attachmentMultipart,c.staffOutputMultipart],want);
   const unauth=await request('/api/v1/capabilities',{method:'GET',headers:{authorization:'invalid'}});await denied(unauth,401,'SIGN_IN_REQUIRED');
  },service,factory);
 }
 assert.deepEqual(f.calls,[]);
});

test('optional owned part service is used only after geometry validation; legacy upload is not invoked',async()=>{
 const f=fixture();let owned=0;
 const factory:MultipartServiceFactory=verify=>({...f.factory(verify),async uploadPart(){throw Error('ordinary path forbidden');},async uploadOwnedPart(s,sid,g,handle){
  assert.deepEqual(await verify(),{principalId:principal,sessionId:session});assert.equal(s.reservationId,reservation);assert.equal(sid,sessionId);assert.deepEqual(g,{partNumber:1,offset:0,bytes:geometry.partBytes});assert.deepEqual(Object.keys(handle),[]);owned++;
  return {...uploading,confirmedParts:1,confirmedBytes:geometry.partBytes};
 }});
 await withApp(f,config,async request=>{
  await denied(await request(route+'/'+sessionId+'/part',{headers:{'content-type':'application/octet-stream','x-talaworks-part-number':'1','x-talaworks-part-offset':'1'},body:Buffer.alloc(1)}),400,'INVALID_REQUEST');
  assert.equal(owned,0);
  const r=await request(route+'/'+sessionId+'/part',{headers:{'content-type':'application/octet-stream','x-talaworks-part-number':'1','x-talaworks-part-offset':'0'},body:Buffer.alloc(geometry.partBytes,9)});
  assert.equal(r.status,200);assert.equal((await r.json()).confirmedParts,1);
 },f.attachment,factory);
 assert.equal(owned,1);assert.deepEqual(f.calls,['status','status']);
});
