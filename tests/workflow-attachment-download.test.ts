import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createWorkflowAttachmentDownload,type WorkflowDownloadRequest} from '../src/workflow/workflow-attachment-download.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const request:WorkflowDownloadRequest={organizationId:id(1),groupId:id(2),applicationId:id(3),visitId:id(4),stepInstanceId:id(5),
 submissionId:id(6),fieldId:id(7),submissionRevision:4,access:'applicant',history:false,attachmentId:id(8)};
const actor=id(9),bytes=Buffer.from('private sample');
const target={...request,actorId:actor,destinationId:id(10),mode:'talaworks_managed' as const,fingerprint:'a'.repeat(64),
 objectId:id(11),generation:'v1',mime:'text/plain',bytes:bytes.length,sha256:createHash('sha256').update(bytes).digest('hex')};
const denied={message:'WORKFLOW_ATTACHMENT_DOWNLOAD_UNAVAILABLE'};
function fixture(next:(check:number)=>unknown=()=>target,data=bytes){
 let checks=0,reads=0;
 const controller=new AbortController();
 const repo={async target(){return next(++checks);}};
 const store={destinationId:target.destinationId,reader(ref:unknown){
  assert.deepEqual(ref,{objectId:target.objectId,generation:'v1'});
  return {async *read(){reads++;yield data.subarray(0,2);yield data.subarray(2);}};
 }};
 const binding={destinationId:store.destinationId,mode:target.mode,fingerprint:target.fingerprint,store};
 const download=createWorkflowAttachmentDownload(repo,[binding]);
 return {get checks(){return checks;},get reads(){return reads;},binding,repo,controller,
  run:(q=request)=>download(actor,q,controller.signal)};
}
test('workflow download returns only verified bytes and checks access twice',async()=>{
 const f=fixture();
 assert.deepEqual(await f.run(),bytes);
 assert.equal(f.checks,2);assert.equal(f.reads,1);
 assert.throws(()=>createWorkflowAttachmentDownload(f.repo,[f.binding,f.binding]),denied);
});
test('workflow rejects malformed requests before authorization',async()=>{
 const f=fixture();
 for(const change of [{history:1},{access:'owner'},{attachmentId:'unknown'},{submissionRevision:0},{objectId:target.objectId}]){
  await assert.rejects(f.run({...request,...change} as WorkflowDownloadRequest),denied);
 }
 assert.equal(f.checks,0);
});
test('workflow refuses mismatched actor, path, revision and destination before any provider read',async()=>{
 for(const change of [{actorId:id(20)},{groupId:id(20)},{fieldId:id(20)},{submissionId:id(20)},{attachmentId:id(20)},
  {history:true},{access:'staff'},{submissionRevision:5},{destinationId:id(20)},{fingerprint:'b'.repeat(64)},{mode:'byos'},{unexpected:true}]){
  const f=fixture(()=>({...target,...change}));
  await assert.rejects(f.run(),denied);
  assert.equal(f.reads,0);
 }
});
test('workflow refuses revoked access or changed generation after a valid read',async()=>{
 for(const change of [{generation:'v2'},{objectId:id(12)},{actorId:id(13)},{submissionRevision:5},{access:'staff'},{fingerprint:'b'.repeat(64)},null]){
  const f=fixture(n=>n===1?target:change&&{...target,...change});
  await assert.rejects(f.run(),denied);
  assert.equal(f.checks,2);assert.equal(f.reads,1);
 }
});
test('workflow withholds truncated, corrupt, oversized and aborted reads',async()=>{
 for(const bad of [bytes.subarray(1),Buffer.alloc(bytes.length),Buffer.concat([bytes,bytes])]){
  const f=fixture(undefined,bad);
  await assert.rejects(f.run(),denied);assert.equal(f.checks,1);
 }
 const f=fixture();
 f.controller.abort();await assert.rejects(f.run(),denied);assert.equal(f.checks,0);
});
