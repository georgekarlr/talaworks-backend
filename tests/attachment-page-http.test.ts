import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import type {AddressInfo} from 'node:net';
import {createApp} from '../src/http/app.ts';
import type {OnlineConfig} from '../src/http/gateway.ts';
import type {AttachmentService} from '../src/http/attachment-service.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submission=uid(1),a=uid(2),b=uid(3),slot=uid(4),token='fixture-access-token-0000000';
const path='/api/v1/data-submissions/'+submission+'/submitted-attachment-pages';
const config:OnlineConfig={url:'https://example.invalid',publishableKey:'sb_publishable_fixture',groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true,attachmentPagesEnabled:true};
const item={attachmentId:a,slotId:slot,label:'Document',bytes:20,mime:'application/pdf'};
const good={submissionId:submission,items:[item,{...item,attachmentId:b}],nextCursor:b};
const service:AttachmentService={async reserve(){throw Error('unexpected reserve');},async transfer(){throw Error('unexpected transfer');},async download(){throw Error('unexpected download');}};
async function withApp(c:OnlineConfig,s:AttachmentService|undefined,work:(request:(suffix:string,init?:RequestInit)=>Promise<Response>,calls:unknown[],setReply:(x:unknown)=>void)=>Promise<void>){
 const calls:unknown[]=[];let reply:unknown=good;
 const provider:typeof fetch=async(input,init)=>{
  const url=new URL(String(input));assert.equal(new Headers(init?.headers).get('authorization'),'Bearer '+token);
  if(url.pathname==='/auth/v1/user')return Response.json({id:uid(9),email:'fixture@example.invalid',email_confirmed_at:'2026-01-01'});
  assert.ok(['/rest/v1/rpc/tw_d2_submitted_attachment_page','/rest/v1/rpc/tw_d2_my_attachment_page'].includes(url.pathname));
  calls.push(JSON.parse(String(init?.body)));return Response.json(reply);
 };
 const app=createApp(c,provider,s);app.listen(0,'127.0.0.1');await once(app,'listening');
 const base='http://127.0.0.1:'+(app.address() as AddressInfo).port;
 try{await work((suffix,init)=>fetch(base+suffix,{...init,headers:{authorization:'Bearer '+token,...init?.headers},signal:AbortSignal.timeout(5000)}),calls,x=>{reply=x;});}
 finally{app.closeAllConnections();await new Promise<void>(resolve=>app.close(()=>resolve()));}
}
test('attachment page is disabled by default or missing prerequisites',async()=>{
 for(const flag of ['attachmentPagesEnabled','attachmentPlanningEnabled','dataProcessingEnabled','dataIntakeEnabled','groupIntakeSettingsEnabled','groupDirectoryEnabled'] as const){
  await withApp({...config,[flag]:false},service,async(request,calls)=>{
   const c=await (await request('/api/v1/capabilities')).json();assert.equal(c.capabilities.attachmentPages,false);
   assert.equal((await request(path+'?limit=2')).status,503);assert.equal(calls.length,0);
  });
 }
 await withApp(config,undefined,async(request,calls)=>{assert.equal((await request(path+'?limit=2')).status,503);assert.equal(calls.length,0);});
});
test('attachment page request and response boundary rejects malformed or private projections',async()=>{
 await withApp(config,service,async(request,calls,setReply)=>{
  const c=await (await request('/api/v1/capabilities')).json();assert.equal(c.capabilities.attachmentPages,true);
  for(const suffix of ['','?limit=0','?limit=101','?limit=1.5','?limit=02','?limit=2&limit=2','?limit=2&after=invalid','?limit=2&after='+a+'&after='+b,'?limit=2&other=1'])assert.equal((await request(path+suffix)).status,400);
  assert.equal((await request(path+'?limit=2',{method:'POST'})).status,405);assert.equal(calls.length,0);
  const ok=await request(path+'?limit=2');assert.equal(ok.status,200);assert.equal(ok.headers.get('cache-control'),'no-store');assert.deepEqual(await ok.json(),good);
  assert.deepEqual(calls[0],{p_submission:submission,p_after:null,p_limit:2});
  for(const bad of [{...good,submissionId:a},{...good,items:[item,item]},{...good,nextCursor:a},{...good,items:[{...item,filename:'private.pdf'},good.items[1]]},{...good,items:[item]}]){
   setReply(bad);assert.equal((await request(path+'?limit=2')).status,503);
  }
  setReply(good);assert.equal((await request(path+'?limit=2&after='+a)).status,503);
  setReply({submissionId:submission,items:[],nextCursor:null});const end=await request(path+'?limit=2&after='+b);assert.equal(end.status,200);assert.deepEqual(await end.json(),{submissionId:submission,items:[],nextCursor:null});
 });
});

test('draft page route requires separate opt-in and binds caller revision',async()=>{
 const draftPath='/api/v1/data-submissions/'+submission+'/draft-attachment-pages';
 const query='?revision=7&limit=2';
 await withApp(config,service,async(request,calls)=>{
  const c=await (await request('/api/v1/capabilities')).json();assert.equal(c.capabilities.draftAttachmentPages,false);
  assert.equal((await request(draftPath+query)).status,503);assert.equal(calls.length,0);
 });
 await withApp({...config,draftAttachmentPagesEnabled:true},service,async(request,calls,setReply)=>{
  const c=await (await request('/api/v1/capabilities')).json();assert.equal(c.capabilities.draftAttachmentPages,true);
  const slotPolicy={slotId:slot,label:'Document',minFiles:1,maxFiles:null,maxBytes:null,allowedMimeTypes:['application/pdf']};
  const response={summary:{submissionId:submission,revision:7,ruleVersion:1,canUpload:true,allocationWithinQuota:true,activeCount:0,blockingCount:0,attachmentRequirementsMet:false,slotCounts:[{slotId:slot,activeCount:0,committedCount:0}]},slots:[slotPolicy],cleanupAvailable:true,items:[],nextCursor:null};
  setReply(response);
  assert.equal((await request(draftPath+'?revision=0&limit=2')).status,400);
  assert.equal((await request(draftPath+query,{method:'POST'})).status,405);assert.equal(calls.length,0);
  const ok=await request(draftPath+query);assert.equal(ok.status,200);assert.deepEqual(await ok.json(),response);
  assert.deepEqual(calls[0],{p_submission:submission,p_revision:7,p_after:null,p_limit:2});
  setReply({...response,summary:{...response.summary,revision:8}});assert.equal((await request(draftPath+query)).status,503);
 });
});

test('released page capability is independent of legacy list and preserves verified download route',async()=>{
 const releasePath='/api/v1/data-submissions/'+submission+'/approval-output-pages';
 const legacyPath='/api/v1/data-submissions/'+submission+'/approval-outputs';
 const reply={submissionId:submission,items:[{...item,available:true}],nextCursor:null};
 let called=0,downloaded=0;let projection:unknown=reply;
 const outputService:AttachmentService={...service,async outputPage(_verify,s,after,limit){assert.equal(s,submission);assert.equal(after,null);assert.equal(limit,1);called++;return projection;},async outputDownload(_verify,s,a,res){assert.equal(s,submission);assert.equal(a,item.attachmentId);downloaded++;res.writeHead(200);res.end();}};
 await withApp(config,service,async request=>{
  const cap=await (await request('/api/v1/capabilities')).json();assert.equal(cap.capabilities.releasedOutputPages,false);
  assert.equal((await request(releasePath+'?limit=1')).status,503);
 });
 await withApp(config,outputService,async request=>{
  const cap=await (await request('/api/v1/capabilities')).json();assert.equal(cap.capabilities.releasedOutputPages,true);assert.equal(cap.capabilities.approvalOutputDownloads,false);
  assert.equal((await request(releasePath+'?limit=0')).status,400);
  assert.equal((await request(releasePath+'?limit=1',{method:'POST'})).status,405);
  assert.equal(called,0);
  const ok=await request(releasePath+'?limit=1');assert.equal(ok.status,200);assert.deepEqual(await ok.json(),reply);
  projection={...reply,items:[{...reply.items[0],objectId:a}]};assert.equal((await request(releasePath+'?limit=1')).status,503);
  assert.equal((await request(legacyPath)).status,503);
  assert.equal((await request(legacyPath+'/'+item.attachmentId+'/download')).status,200);assert.equal(downloaded,1);
 });
});

test('staff paged commands are independently gated and return only bounded receipts',async()=>{
 const pagePath='/api/v1/data-submissions/'+submission+'/staff-output-pages',commandPath='/api/v1/data-submissions/'+submission+'/staff-output-commands';
 const query='?caseRevision=7&limit=1',command={caseRevision:7,command:{kind:'create',caseRevision:7}};
 const page={summary:{submissionId:submission,caseRevision:7,policy:'required_files',draftId:null,revision:null,released:false,activeCount:0,blockingCount:0,slotCounts:[{slotId:slot,activeCount:0,committedCount:0}],outputRequirementsMet:false,canReviewRelease:false},slots:[{slotId:slot,label:'Document',minFiles:1,maxFiles:null,maxBytes:null,allowedMimeTypes:['application/pdf']}],items:[],allowedCommands:['create'],nextCursor:null};
 const receipt={kind:'create',submissionId:submission,caseRevision:7,draftId:a,revision:1,released:false};
 let calls=0;let response:unknown=receipt;
 const staff:AttachmentService={...service,async staffOutputPage(_verify,r){assert.equal(r.discover,true);assert.equal(r.caseRevision,7);calls++;return page;},async staffOutputCommand(_verify,s,rev,c){assert.equal(s,submission);assert.equal(rev,7);assert.deepEqual(c,command.command);calls++;return response;}};
 const post=(body:unknown):RequestInit=>({method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body)});
 await withApp(config,service,async request=>{
  assert.equal((await (await request('/api/v1/capabilities')).json()).capabilities.staffOutputPages,false);
  assert.equal((await request(pagePath+query)).status,503);assert.equal((await request(commandPath,post(command))).status,503);
 });
 await withApp(config,staff,async request=>{
  const c=await (await request('/api/v1/capabilities')).json();assert.equal(c.capabilities.staffOutputPages,true);assert.equal(c.capabilities.approvalOutputManagement,false);
  assert.equal((await request(pagePath+'?limit=1')).status,400);
  assert.equal((await request(commandPath,post({...command,caseRevision:8}))).status,400);
  assert.equal(calls,0);
  const p=await request(pagePath+query);assert.equal(p.status,200);assert.deepEqual(await p.json(),page);
  const result=await request(commandPath,post(command));assert.equal(result.status,200);assert.deepEqual(await result.json(),receipt);
  response={...receipt,items:[]};assert.equal((await request(commandPath,post(command))).status,503);
 });
});
