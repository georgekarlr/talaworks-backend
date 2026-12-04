import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createMultipartCommitService,type MultipartCommitReceipt} from '../src/storage/multipart-commit.ts';
import type {MultipartScope,MultipartWork} from '../src/storage/multipart-orchestrator.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
import {planMultipart} from '../src/storage/multipart-contract.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const sessionId=uid(3),objectId=uid(4),destinationId=uid(5),attemptId=uid(6),fingerprint='a'.repeat(64),generation='fixture-generation';
const data=Buffer.alloc(5000001,8),g=planMultipart(data.length),sha256=createHash('sha256').update(data).digest('hex');
const target={...g,sessionId,objectId,destinationId,sha256,expiresAt:200};
const status:MultipartWork={action:'status',progress:{...g,sessionId,state:'finalize_pending',confirmedParts:g.partCount,confirmedBytes:g.bytes,pendingPart:null},target,transferAttemptId:attemptId,fingerprint,mode:'talaworks_managed',providerId:generation,partAttemptId:null,intents:[],finished:true};
const applicant:MultipartScope={submissionId:uid(1),draftId:null,reservationId:uid(2),caseRevision:1,revision:1};
const signal=()=>new AbortController().signal;
function fixture(scope=applicant){
 const calls:string[]=[];let committed=false,lose=false,invalid=false,corrupt=false,actorSwitchAt=0,verified=0,failLookup=false,time=100;
 let abortOnRead:AbortController|undefined;
 const expected:MultipartCommitReceipt={attachmentId:uid(7),submissionId:scope.submissionId,slotId:uid(8),revision:scope.revision+1,bytes:data.length,mime:'application/pdf',...(scope.draftId?{draftId:scope.draftId}:{})};
 const args=[scope.submissionId,scope.draftId,scope.reservationId,scope.caseRevision,scope.revision,sessionId];
 const pool:TransferPool={async connect(){let pending=false;return {async query(sql,params){
  if(sql.includes('attachment_bind_runtime')){assert.deepEqual(JSON.parse(String(params?.[0])),[{destinationId,mode:'talaworks_managed',fingerprint}]);return {rows:[{ready:true}]};}
  if(sql.includes('tw_identity.service_multipart_lookup_commit(')){calls.push('lookup');assert.deepEqual(params,args);if(failLookup)throw Error('denied');return {rows:[{value:committed?expected:null}]};}
  if(sql.includes('tw_identity.service_multipart_scoped_work(')){calls.push('status');assert.deepEqual(params,[...args,'status',null,null,null,null,null]);return {rows:[{value:status}]};}
  if(sql.includes('tw_identity.service_multipart_commit_verified(')){calls.push('write');assert.deepEqual(params,[...args,attemptId,objectId,destinationId,fingerprint,'talaworks_managed',generation,data.length,sha256,200]);pending=true;return {rows:[{value:invalid?{...expected,generation}:expected}]};}
  if(sql==='COMMIT'&&pending){calls.push('ack');committed=true;if(lose){lose=false;throw Error('lost commit');}}
  if(sql==='ROLLBACK'){pending=false;calls.push('rollback');}
  return {rows:[]};},release(){}};}};
 const store={destinationId,reader(ref:{objectId:string;generation:string}){assert.deepEqual(ref,{objectId,generation});return {async *read(){calls.push('read');yield corrupt?Buffer.alloc(data.length):data;abortOnRead?.abort();}};}};
 const bindings=[{destinationId,mode:'talaworks_managed' as const,fingerprint,store}];
 const api=createMultipartCommitService(pool,async()=>{verified++;return {principalId:uid(9),sessionId:uid(actorSwitchAt===verified?11:10)};},bindings,()=>time);
 return {api,calls,expected,lose:()=>{lose=true;},invalid:()=>{invalid=true;},corrupt:()=>{corrupt=true;},switchAt:(n:number)=>{actorSwitchAt=n;},denyLookup:()=>{failLookup=true;},setTime:(n:number)=>{time=n;},abortOnRead:(c:AbortController)=>{abortOnRead=c;}};
}
test('applicant and staff commit only after verified full readback and two status checks',async()=>{
 for(const s of [applicant,{...applicant,draftId:uid(20),revision:4}]){
  const f=fixture(s);assert.deepEqual(await f.api(s,sessionId,signal()),f.expected);
  assert.deepEqual(f.calls,['lookup','status','read','status','write','ack']);
 }
});
test('lost commit acknowledgement requires explicit read-only recovery, no duplicate write or read',async()=>{
 const f=fixture();f.lose();await assert.rejects(f.api(applicant,sessionId,signal()),/MULTIPART_COMMIT_UNCONFIRMED/);
 assert.deepEqual(await f.api(applicant,sessionId,signal()),f.expected);
 assert.equal(f.calls.filter(x=>x==='write').length,1);assert.equal(f.calls.filter(x=>x==='read').length,1);
 assert.equal(f.calls.at(-1),'lookup');
});
test('invalid receipt is rejected inside transaction, before commit acknowledgement',async()=>{
 const f=fixture();f.invalid();await assert.rejects(f.api(applicant,sessionId,signal()));assert.ok(f.calls.includes('rollback'));assert.equal(f.calls.includes('ack'),false);
});
test('changed actor session at commit or during status checks prevents write',async()=>{
 for(const n of [2,3,4]){const f=fixture();f.switchAt(n);await assert.rejects(f.api(applicant,sessionId,signal()));assert.equal(f.calls.includes('write'),false);}
});
test('corruption, cancellation, expired input and denied lookup fail without mutation',async()=>{
 const f=fixture();f.corrupt();await assert.rejects(f.api(applicant,sessionId,signal()));assert.equal(f.calls.includes('write'),false);
 const a=fixture(),c=new AbortController();a.abortOnRead(c);await assert.rejects(a.api(applicant,sessionId,c.signal));assert.equal(a.calls.includes('write'),false);
 const b=fixture();b.setTime(200);await assert.rejects(b.api(applicant,sessionId,signal()));assert.equal(b.calls.includes('write'),false);
 const d=fixture();d.denyLookup();await assert.rejects(d.api(applicant,sessionId,signal()));assert.equal(d.calls.includes('read'),false);
});
