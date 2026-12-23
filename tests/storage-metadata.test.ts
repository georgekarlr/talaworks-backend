import test from 'node:test';
import assert from 'node:assert/strict';
import {createStorageMetadataAdapter,projectAttachmentStatus} from '../src/workers/storage-metadata-adapter.ts';
import {storageOutboundResponseLimit} from '../src/workers/user-storage-outbound-policy.ts';
import {MAX_STORAGE_JSON_RESPONSE} from '../src/workers/storage-response.ts';

const uid=(n:number)=>'20000000-0000-4000-8000-'+String(n).padStart(12,'0');
const project='https://fixture.supabase.co',submissionId=uid(1),reservationId=uid(2);
const root='/api/v1/data-submissions/'+submissionId,cancel='/attachment-reservations/'+reservationId+'/remove';
const acknowledgment='/output-acknowledgment';
const slot={slotId:uid(3),label:'Document',minFiles:1,maxFiles:2,maxBytes:null,allowedMimeTypes:['text/plain']};
const reserved={reservationId,slotId:slot.slotId,bytes:9,mime:'text/plain',expiresAt:12345,status:'expired',attachmentId:null,canRemove:true};
const status={submissionId,revision:3,ruleVersion:2,cleanupAvailable:true,canUpload:false,slots:[slot],items:[reserved]};
const post={method:'POST',body:'{}',redirect:'manual',cache:'no-store'} as const;

test('attachment metadata can only use session verification and its own account RPC',()=>{
 const routes=[
  ['/attachments','tw_d2_my_attachment_status'],['/draft-attachment-pages','tw_d2_my_attachment_page'],
  ['/submitted-attachment-pages','tw_d2_submitted_attachment_page'],[cancel,'tw_d2_request_attachment_removal'],
  [acknowledgment,'tw_d2_acknowledge_output']
 ];
 for(const [suffix,rpc] of routes){
  const route={path:root+suffix,method:suffix===cancel||suffix===acknowledgment?'POST':'GET'};
  const call=(name:string)=>storageOutboundResponseLimit(project,route,'identity',project+'/rest/v1/rpc/'+name,post);
  assert.equal(call('tw_c2_session'),MAX_STORAGE_JSON_RESPONSE);
  assert.equal(call(rpc),MAX_STORAGE_JSON_RESPONSE);
  for(const [,other] of routes)if(other!==rpc)assert.throws(()=>call(other));
  assert.throws(()=>storageOutboundResponseLimit(project,route,'user-storage',project+'/rest/v1/rpc/tw_user_storage_resolve_scope',post));
  assert.throws(()=>storageOutboundResponseLimit(project,route,'provider','https://api.backblazeb2.com/b2api/v4/b2_authorize_account',{redirect:'manual',cache:'no-store'}));
 }
});

test('the cancellation response must match the draft and exclude the cancelled reservation',async()=>{
 const body=JSON.stringify({expectedRevision:3,confirm:true});
 const request=()=>new Request('https://api.example.test'+root+cancel,{method:'POST',body,headers:{
  'content-type':'application/json','content-length':String(body.length)
 }});
 const signal=new AbortController().signal;
 let calls=0;
 const run=(response:unknown,enabled=true)=>createStorageMetadataAdapter(async(name,args)=>{
  calls++;
  assert.equal(name,'tw_d2_request_attachment_removal');
  assert.deepEqual(args,{p_submission:submissionId,p_res:reservationId,p_revision:3,p_confirm:true});
  return response;
 },enabled)(request(),signal);
 const done={...status,revision:4,items:[]};
 await assert.rejects(run(done,false),/SERVICE_UNAVAILABLE/);
 assert.equal(calls,0);
 for(const bad of [status,{...done,revision:2},{...done,revision:5},{...done,submissionId:uid(8)},
  {...done,items:[{...reserved,status:'removal_pending',canRemove:false}]}]){
  await assert.rejects(run(bad),/SERVICE_UNAVAILABLE/);
 }
 for(const revision of [3,4]){
  const expected={...done,revision};
  assert.deepEqual(await (await run(expected)).json(),expected);
 }
});

test('status rejects unexpected fields, invalid types and cancellation claims on attempted files',()=>{
 assert.deepEqual(projectAttachmentStatus(status,submissionId),status);
 for(const item of [{...reserved,privateField:'hidden'},{...reserved,status:['expired']},
  {...reserved,status:'unconfirmed'},{...reserved,status:'committed',attachmentId:uid(4)}]){
  assert.throws(()=>projectAttachmentStatus({...status,items:[item]},submissionId),/SERVICE_UNAVAILABLE/);
 }
});

test('receipt confirmation is explicit, single-attempt and bound to an approved release',async()=>{
 const input={releaseId:uid(4),receiptId:uid(5),confirm:true};
 const at='2026-12-23T09:00:00+08:00';
 const receipt={releaseId:input.releaseId,acknowledgedAt:at,documentCount:1};
 const workflow={state:'approved',decision:'approved',closedAt:null,history:[{state:'approved',reason:'Reviewed',createdAt:at}],outputReceipt:receipt};
 const good={submissionId,workflow};
 let calls=0;
 function run(reply:unknown,body:unknown=input,enabled=true){
  const data=JSON.stringify(body);
  const request=new Request('https://api.example.test'+root+acknowledgment,{method:'POST',body:data,
   headers:{'content-type':'application/json','content-length':String(Buffer.byteLength(data))}});
  return createStorageMetadataAdapter(async(name,args)=>{
   calls++;
   assert.equal(name,'tw_d2_acknowledge_output');
   assert.deepEqual(args,{p_id:submissionId,p_receipt:input.receiptId,p_release:input.releaseId,p_confirm:true});
   if(reply instanceof Error)throw reply;
   return reply;
  },false,enabled)(request,new AbortController().signal);
 }
 await assert.rejects(run(good,input,false),/SERVICE_UNAVAILABLE/);
 for(const body of [{...input,confirm:false},{...input,releaseId:'bad'},{...input,submissionId},{}])
  await assert.rejects(run(good,body),/INVALID_REQUEST/);
 assert.equal(calls,0);
 await assert.rejects(run(Error('lost response')),/lost response/);
 assert.equal(calls,1);
 for(const bad of [{...good,submissionId:uid(6)},{...good,provider:'hidden'},
  {submissionId,workflow:{...workflow,decision:'rejected'}},
  ...[{releaseId:uid(8)},{documentCount:0},{acknowledgedAt:null},{acknowledgedAt:'bad'},{privateKey:'hidden'}]
   .map(change=>({submissionId,workflow:{...workflow,outputReceipt:{...receipt,...change}}}))]){
  await assert.rejects(run(bad),/SERVICE_UNAVAILABLE/);
 }
 for(const result of [good,{submissionId,workflow:{...workflow,state:'closed',closedAt:at,
  history:[...workflow.history,{state:'closed',reason:'Done',createdAt:at}]}}]){
  assert.deepEqual(await (await run(result)).json(),result);
 }
});
