import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {bindHttpMultipart,createHttpMultipartRepository,createHttpStaffMultipartRepository} from '../src/storage/http-multipart-repository.ts';
import {createHttpMultipartCommit,createHttpStaffMultipartCommit} from '../src/storage/http-multipart-commit.ts';
import type {MultipartHttpOperation} from '../src/storage/attachment-http-identity.ts';
import type {MultipartScope,MultipartWork} from '../src/storage/multipart-orchestrator.ts';
import {planMultipart,partGeometry} from '../src/storage/multipart-contract.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const sessionId=uid(3),objectId=uid(4),destinationId=uid(5),attemptId=uid(6),partAttemptId=uid(7),fingerprint='a'.repeat(64),generation='fixture-generation';
const data=Buffer.alloc(5000001,8),g=planMultipart(data.length),sha256=createHash('sha256').update(data).digest('hex');
const target={...g,sessionId,objectId,destinationId,sha256,expiresAt:200};
const progress={...g,sessionId,state:'start_pending' as const,confirmedParts:0,confirmedBytes:0,pendingPart:null};
const start:MultipartWork={action:'start',progress,target,transferAttemptId:attemptId,fingerprint,mode:'talaworks_managed',providerId:null,partAttemptId:null,intents:[],finished:false};
const uploading:MultipartWork={...start,action:'status',progress:{...progress,state:'uploading'},providerId:generation};
const first={...partGeometry(g,1),sha1:'a'.repeat(40),sha256:'b'.repeat(64)};
const write:MultipartWork={...uploading,action:'write',partAttemptId,progress:{...uploading.progress,pendingPart:1}};
const status:MultipartWork={...uploading,progress:{...progress,state:'finalize_pending',confirmedParts:g.partCount,confirmedBytes:g.bytes,pendingPart:null},finished:true};
const scope:MultipartScope={submissionId:uid(1),draftId:null,reservationId:uid(2),caseRevision:1,revision:1};
const manifest=[{destinationId,mode:'talaworks_managed' as const,fingerprint}];
const actor={principalId:uid(9),sessionId:uid(10)};
test('candidate maps exact applicant work and known evidence; pins actor/session',async()=>{
 let value:unknown=start;let checks=0;
 const calls:{op:MultipartHttpOperation;args:Record<string,unknown>}[]=[];
 const context=bindHttpMultipart(async()=>{checks++;return checks<4?actor:{...actor,sessionId:uid(11)};},manifest);
 const repo=createHttpMultipartRepository({async multipart(op,args){calls.push({op,args});return value;}},context);
 assert.deepEqual(await repo.begin(scope),start);
 assert.deepEqual(calls[0],{op:'begin',args:{p_actor:actor.principalId,p_actor_session:actor.sessionId,p_manifest:manifest,p_submission:scope.submissionId,p_draft:null,p_res:scope.reservationId,p_case_revision:1,p_revision:1}});
 value=uploading.progress;
 assert.deepEqual(await repo.record(start,{kind:'start',providerId:generation}),uploading.progress);
 assert.equal(checks,1);assert.equal(Object.hasOwn(calls[1].args,'p_actor'),false);
 value=uploading;await repo.status(scope,sessionId);
 value=write;await repo.claimPart(scope,sessionId,first);
 assert.equal(calls[3].args.p_kind,'part');assert.equal(calls[3].args.p_sha256,first.sha256);
 value={...write.progress,confirmedParts:1,confirmedBytes:5000000,pendingPart:null};
 await repo.record(write,{kind:'part',providerId:generation,partAttemptId,intent:first});
 assert.equal(calls[4].args.p_attempt,attemptId);assert.equal(calls[4].args.p_part_attempt,partAttemptId);
 await assert.rejects(repo.status(scope,sessionId));assert.equal(calls.length,5);
 await assert.rejects(repo.begin({...scope,draftId:uid(22)}));assert.equal(calls.length,5);
});
test('candidate denies foreign bindings, wrong evidence and malformed manifest without extra requests',async()=>{
 let count=0;
 const repo=createHttpMultipartRepository({async multipart(){count++;return {...start,fingerprint:'c'.repeat(64)};}},bindHttpMultipart(async()=>actor,manifest));
 await assert.rejects(repo.begin(scope));assert.equal(count,1);
 await assert.rejects(repo.record(write,{kind:'part',providerId:'other',partAttemptId,intent:first}));assert.equal(count,1);
 for(const m of [[],[manifest[0],manifest[0]],[{...manifest[0],fingerprint:'bad'}]])assert.throws(()=>bindHttpMultipart(async()=>actor,m));
});
function commitFixture(staff=false){
 const activeScope=staff?{...scope,draftId:uid(22)}:scope;
 const calls:string[]=[];let committed=false,lose=false,corrupt=false,switchAt=0,checks=0;
 const receipt={attachmentId:uid(12),submissionId:activeScope.submissionId,slotId:uid(13),revision:2,bytes:g.bytes,mime:'application/pdf',...(staff?{draftId:activeScope.draftId}:{})};
 const invoke=async(op:MultipartHttpOperation,args:Record<string,unknown>)=>{
  calls.push(op);assert.equal(args.p_draft,activeScope.draftId);assert.equal(args.p_actor,actor.principalId);assert.equal(args.p_actor_session,actor.sessionId);assert.deepEqual(args.p_manifest,manifest);
  if(op==='lookup')return committed?receipt:null;
  if(op==='work'){assert.equal(args.p_kind,'status');return status;}
  if(op==='commit'){assert.equal(args.p_generation,generation);assert.equal(args.p_sha256,sha256);assert.equal(args.p_bytes,g.bytes);assert.equal(args.p_expires_ms,200);committed=true;if(lose){lose=false;throw Error('lost acknowledgement');}return receipt;}
  throw Error('unexpected operation');
 };
 const verify=async()=>{checks++;return checks===switchAt?{...actor,sessionId:uid(20)}:actor;};
 const bindings=[{...manifest[0],store:{destinationId,reader(ref){assert.deepEqual(ref,{objectId,generation});return {async *read(){calls.push('read');yield corrupt?Buffer.alloc(data.length):data;}};}}}];
 const api=staff?createHttpStaffMultipartCommit({staffMultipart:invoke},verify,bindings,()=>100):createHttpMultipartCommit({multipart:invoke},verify,bindings,()=>100);
 return {api,calls,receipt,activeScope,lose:()=>{lose=true;},corrupt:()=>{corrupt=true;},switchAt:(n:number)=>{switchAt=n;}};
}
test('HTTP commit performs canonical lookup, two authorized status reads, full readback, then commit',async()=>{
 const f=commitFixture();assert.deepEqual(await f.api(scope,sessionId,new AbortController().signal),f.receipt);assert.deepEqual(f.calls,['lookup','work','read','work','commit']);
});
test('lost acknowledgement recovers only by explicit lookup, without another read or write',async()=>{
 const f=commitFixture();f.lose();await assert.rejects(f.api(scope,sessionId,new AbortController().signal));assert.deepEqual(await f.api(scope,sessionId,new AbortController().signal),f.receipt);assert.deepEqual(f.calls,['lookup','work','read','work','commit','lookup']);
});
test('corrupt readback or switched actor prevents commit',async()=>{
 const f=commitFixture();f.corrupt();await assert.rejects(f.api(scope,sessionId,new AbortController().signal));assert.equal(f.calls.includes('commit'),false);
 for(const n of [2,3,4]){const x=commitFixture();x.switchAt(n);await assert.rejects(x.api(scope,sessionId,new AbortController().signal));assert.equal(x.calls.includes('commit'),false);}
});

test('staff repository requires staff scope and routes evidence separately',async()=>{
 const staffScope={...scope,draftId:uid(22)};const calls:{op:MultipartHttpOperation;args:Record<string,unknown>}[]=[];let value:unknown=start;
 const repo=createHttpStaffMultipartRepository({async staffMultipart(op,args){calls.push({op,args});return value;}},bindHttpMultipart(async()=>actor,manifest));
 await assert.rejects(repo.begin(scope));assert.equal(calls.length,0);
 assert.deepEqual(await repo.begin(staffScope),start);assert.equal(calls[0].args.p_draft,staffScope.draftId);
 value=uploading.progress;assert.deepEqual(await repo.record(start,{kind:'start',providerId:generation}),uploading.progress);
 assert.equal(Object.hasOwn(calls[1].args,'p_actor'),false);
});
test('staff commit verifies full object and recovers exact draft receipt after lost response',async()=>{
 const f=commitFixture(true);await assert.rejects(f.api(scope,sessionId,new AbortController().signal));assert.equal(f.calls.length,0);
 f.lose();await assert.rejects(f.api(f.activeScope,sessionId,new AbortController().signal));
 assert.deepEqual(await f.api(f.activeScope,sessionId,new AbortController().signal),f.receipt);
 assert.deepEqual(f.calls,['lookup','work','read','work','commit','lookup']);
 const corrupt=commitFixture(true);corrupt.corrupt();await assert.rejects(corrupt.api(corrupt.activeScope,sessionId,new AbortController().signal));assert.equal(corrupt.calls.includes('commit'),false);
});
