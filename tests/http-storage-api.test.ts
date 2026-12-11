import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import type {AddressInfo} from 'node:net';
import {createApp} from '../src/http/app.ts';
import {composeHttpStorageApi} from '../src/http/http-storage-api.ts';
import {createHttpStorageRuntime} from '../src/storage/http-storage-runtime.ts';
import {storageRoute} from '../src/workers/storage-routes.ts';
import type {OnlineConfig} from '../src/http/gateway.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const sub=uid(1),principal=uid(2),session=uid(3),draft=uid(4),resId=uid(5),slot=uid(6),att=uid(7),token='fixture-user-token-000000000000';
const api='/api/v1/data-submissions/'+sub;
const config:OnlineConfig={url:'https://example.supabase.co',publishableKey:'sb_publishable_fixture',groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true};
const review={enabled:true,reviewed:true,fileLifecycle:true,staffPages:true,staffTransfers:true,multipart:true};
const runtimeConfig={review,machine:{reviewed:true,issuanceReviewed:true,url:config.url,publishableKey:config.publishableKey,purpose:'transfer' as const,subject:uid(8),email:'fixture@example.invalid',password:'x'.repeat(40)},managed:[{destinationId:uid(9),accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'fixture-key',applicationKey:'synthetic-secret-fixture-123'}]};
test('exact inventory admits paged and binary operations but not legacy unbounded or cleanup paths',()=>{
 for(const [path,feature,framing,query] of [
  [api+'/draft-attachment-pages','base','none','draftPage'],
  [api+'/submitted-attachment-pages','base','none','submittedPage'],
  [api+'/attachment-reservations/'+resId+'/remove','base','json','none'],
  [api+'/attachment-reservations/'+resId+'/transfer','base','binary','none'],
  [api+'/staff-output-pages','staffPages','none','staffPage'],
  [api+'/approval-output-pages','releasedPages','none','releasedPage'],
  [api+'/output-drafts/'+draft+'/output-reservations/'+resId+'/multipart/'+uid(10)+'/part','staffMultipart','binary','none'],
  [api+'/attachment-reservations/'+resId+'/multipart/'+uid(10)+'/commit','multipart','empty','none']
 ]){const r=storageRoute(path);assert.ok(r);assert.deepEqual([r.feature,r.framing,r.query],[feature,framing,query]);}
 for(const path of [api+'/submitted-attachments',api+'/approval-outputs',api+'/output-management',api+'/cleanup',api+'/attachment-reservations/'+resId+'/transfer/extra',api.replace(sub,'bad')+'/attachments'])assert.equal(storageRoute(path),undefined);
});
test('candidate app preserves caller-authorized attachment page/status/removal contracts and staff multipart gate',async()=>{
 const calls:{path:string;args:unknown}[]=[];
 const status={summary:{submissionId:sub},items:[]};
 const page={summary:{submissionId:sub,revision:7,ruleVersion:1,canUpload:true,allocationWithinQuota:true,activeCount:1,blockingCount:0,attachmentRequirementsMet:true,slotCounts:[{slotId:slot,activeCount:1,committedCount:1}]},slots:[{slotId:slot,label:'Document',minFiles:1,maxFiles:1,maxBytes:null,allowedMimeTypes:['application/pdf']}],cleanupAvailable:true,items:[{reservationId:resId,slotId:slot,bytes:10,mime:'application/pdf',expiresAt:1000,status:'committed',attachmentId:att,canRemove:true}],nextCursor:null};
 const submitted={submissionId:sub,items:[{attachmentId:att,slotId:slot,label:'Document',bytes:10,mime:'application/pdf'}],nextCursor:null};
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input));assert.equal(u.origin,config.url);
  assert.equal(new Headers(init?.headers).get('authorization'),'Bearer '+token);
  if(u.pathname==='/auth/v1/user')return Response.json({id:principal,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01'});
  if(u.pathname.endsWith('/tw_c2_session'))return Response.json({principal:{principalId:principal},session:{principalId:principal,sessionId:session,authMethod:'native_tala'},identities:[{}]});
  calls.push({path:u.pathname,args:JSON.parse(String(init?.body))});
  if(u.pathname.endsWith('tw_d2_my_attachment_page'))return Response.json(page);
  if(u.pathname.endsWith('tw_d2_submitted_attachment_page'))return Response.json(submitted);
  if(u.pathname.endsWith('tw_d2_my_attachment_status')||u.pathname.endsWith('tw_d2_request_attachment_removal'))return Response.json(status);
  throw Error('unexpected provider');
 };
 const runtime=createHttpStorageRuntime(runtimeConfig,async()=>{throw Error('machine must not be used');})!;
 const composed=composeHttpStorageApi(config,runtime);
 assert.throws(()=>composeHttpStorageApi({...config,attachmentPlanningEnabled:false},runtime));
 const server=createApp(composed.config,http,composed.service,composed.multipartFactory);
 server.listen(0,'127.0.0.1');await once(server,'listening');
 try{
  const base='http://127.0.0.1:'+(server.address() as AddressInfo).port;
  const get=(path:string)=>fetch(base+path,{headers:{authorization:'Bearer '+token}});
  const post=(path:string,body:unknown)=>fetch(base+path,{method:'POST',headers:{authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify(body)});
  const caps=(await (await get('/api/v1/capabilities')).json()).capabilities;
  assert.equal(caps.attachmentPages,true);assert.equal(caps.draftAttachmentPages,true);assert.equal(caps.attachmentMultipart,true);assert.equal(caps.staffOutputMultipart,false);assert.equal(caps.approvalOutputDownloads,false);
  assert.deepEqual(await (await get(api+'/draft-attachment-pages?revision=7&limit=1')).json(),page);
  assert.deepEqual(await (await get(api+'/submitted-attachment-pages?limit=1')).json(),submitted);
  assert.deepEqual(await (await get(api+'/attachments')).json(),status);
  assert.deepEqual(await (await post(api+'/attachment-reservations/'+resId+'/remove',{expectedRevision:7,confirm:true})).json(),status);
  assert.equal((await get(api+'/draft-attachment-pages?revision=7&limit=101')).status,400);
  assert.equal((await post(api+'/attachment-reservations/'+resId+'/remove',{expectedRevision:7,confirm:false})).status,400);
  const denied=await post(api+'/output-drafts/'+draft+'/output-reservations/'+resId+'/multipart',{});assert.equal(denied.status,503);
  assert.deepEqual(calls.map(c=>c.path.split('/').at(-1)),['tw_d2_my_attachment_page','tw_d2_submitted_attachment_page','tw_d2_my_attachment_status','tw_d2_request_attachment_removal']);
  assert.deepEqual(calls[3].args,{p_submission:sub,p_res:resId,p_revision:7,p_confirm:true});
 }finally{server.closeAllConnections();await new Promise<void>(resolve=>server.close(()=>resolve()));}
});
