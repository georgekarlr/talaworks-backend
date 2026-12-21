import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createMultipartBodyCollector,createMultipartOrchestrator,parseMultipartWork,type OwnedMultipartBody,type MultipartRepository,type MultipartWork,type MultipartEvidence,type MultipartScope,type MultipartStore} from '../src/storage/multipart-orchestrator.ts';
import {createMultipartRepository} from '../src/storage/multipart-repository.ts';
import {planMultipart,partGeometry,type PartIntent,type MultipartProgress} from '../src/storage/multipart-contract.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope:MultipartScope={submissionId:uid(1),draftId:null,reservationId:uid(2),caseRevision:1,revision:1};
const sessionId=uid(3),objectId=uid(4),destinationId=uid(5),transferAttemptId=uid(6),partAttemptId=uid(7),providerId='fixture-generation',fingerprint='a'.repeat(64);
const data=Buffer.alloc(5000001,4),geometry=planMultipart(data.length);
const target={...geometry,sessionId,objectId,destinationId,sha256:createHash('sha256').update(data).digest('hex'),expiresAt:Date.now()+300000};
const intents=[1,2].map(n=>{const p=partGeometry(geometry,n),bytes=data.subarray(p.offset,p.offset+p.bytes);return {...p,sha1:createHash('sha1').update(bytes).digest('hex'),sha256:createHash('sha256').update(bytes).digest('hex')};});
function progress(state:MultipartProgress['state'],confirmedParts=0,pendingPart:number|null=null):MultipartProgress{return {...geometry,sessionId,state,confirmedParts,confirmedBytes:Math.min(geometry.bytes,confirmedParts*geometry.partBytes),pendingPart};}
function envelope(action:MultipartWork['action'],p:MultipartProgress,finished=false):MultipartWork{
 return {action,progress:p,target,transferAttemptId,fingerprint,mode:'talaworks_managed',providerId:p.state==='start_pending'?null:providerId,partAttemptId:['write','reconcile','confirmed'].includes(action)?partAttemptId:null,intents:action==='finish'?intents:[],finished};
}
function fixture(){
 const calls:string[]=[];let state:MultipartProgress=progress('start_pending'),started=false,finished=false,providerStarted=false,providerFinished=false;
 const stored=new Set<number>();let lose:'begin'|'claim'|'start'|'part'|'finish'|'marker'|null=null;
 function fault(kind:typeof lose){if(lose===kind){lose=null;throw Error('lost result');}}
 const repo:MultipartRepository={
  async begin(){calls.push('begin');const a=started?(state.state==='start_pending'?'reconcile_start':'status'):'start';started=true;fault('begin');return envelope(a,state,finished);},
  async status(){calls.push('status');return envelope('status',state,finished);},
  async claimPart(_s,_id,i){calls.push('claim');if(i.partNumber<=state.confirmedParts)return envelope('confirmed',state);const a=state.pendingPart===i.partNumber?'reconcile':'write';state=progress('uploading',state.confirmedParts,i.partNumber);fault('claim');return envelope(a,state);},
  async beginFinish(){calls.push('intent-finish');if(finished)return envelope('finished',state,true);const a=state.state==='finalize_pending'?'reconcile_finish':'finish';state=progress('finalize_pending',2);return envelope(a,state);},
  async record(_w,e:MultipartEvidence){calls.push('record-'+e.kind);fault('marker');if(e.kind==='start')state=progress('uploading');else if(e.kind==='part')state=progress('uploading',e.intent.partNumber);else finished=true;return state;}
 };
 const evidence=(i:PartIntent)=>({partNumber:i.partNumber,bytes:i.bytes,sha1:i.sha1,sha256:i.sha256});
 const store:MultipartStore={destinationId,
  async start(){calls.push('start');providerStarted=true;fault('start');return {objectId,providerId};},
  async reconcileStart(){calls.push('reconcile-start');if(!providerStarted)throw Error();return {objectId,providerId};},
  async uploadPart(_t,_r,i){calls.push('write-part');stored.add(i.partNumber);fault('part');return evidence(i);},
  async reconcilePart(_t,_r,i){calls.push('reconcile-part');if(!stored.has(i.partNumber))throw Error();return evidence(i);},
  async finish(){calls.push('finish');providerFinished=true;fault('finish');return {objectId,generation:providerId};},
  async reconcileFinished(){calls.push('reconcile-finish');if(!providerFinished)throw Error();return {objectId,generation:providerId};}
 };
 return {api:createMultipartOrchestrator(repo,()=>store),calls,lose:(x:typeof lose)=>{lose=x;},repo,store};
}
const sig=()=>new AbortController().signal;
const part=(f:ReturnType<typeof fixture>,n:number)=>{const i=intents[n-1];return f.api.uploadPart(scope,sessionId,i,data.subarray(i.offset,i.offset+i.bytes),sig());};
test('durable intents authorize one mutation, lost acknowledgments reconcile without writes',async()=>{
 const f=fixture();f.lose('start');
 await assert.rejects(f.api.begin(scope,sig()));
 assert.equal((await f.api.begin(scope,sig())).state,'uploading');
 f.lose('part');await assert.rejects(part(f,1));
 assert.equal((await part(f,1)).confirmedParts,1);
 assert.equal((await part(f,1)).confirmedParts,1);
 f.lose('marker');await assert.rejects(part(f,2));
 assert.equal((await part(f,2)).confirmedBytes,data.length);
 f.lose('finish');await assert.rejects(f.api.finish(scope,sessionId,sig()));
 assert.equal((await f.api.finish(scope,sessionId,sig())).providerFinished,true);
 assert.equal((await f.api.finish(scope,sessionId,sig())).providerFinished,true);
 assert.equal(f.calls.filter(x=>x==='start').length,1);
 assert.equal(f.calls.filter(x=>x==='write-part').length,2);
 assert.equal(f.calls.filter(x=>x==='finish').length,1);
 assert.equal(f.calls.filter(x=>x==='reconcile-finish').length,1);
});
test('unacknowledged intent transaction never performs a provider write',async()=>{
 const a=fixture();a.lose('begin');await assert.rejects(a.api.begin(scope,sig()));
 await assert.rejects(a.api.begin(scope,sig()));assert.equal(a.calls.includes('start'),false);
 const f=fixture();await f.api.begin(scope,sig());f.lose('claim');await assert.rejects(part(f,1));await assert.rejects(part(f,1));
 assert.equal(f.calls.includes('write-part'),false);
});
test('wrong part bytes and cancelled input fail before claim or provider mutation',async()=>{
 const f=fixture();await f.api.begin(scope,sig());const i=intents[0];
 await assert.rejects(f.api.uploadPart(scope,sessionId,i,Buffer.alloc(i.bytes),sig()));
 const c=new AbortController();c.abort();await assert.rejects(f.api.uploadPart(scope,sessionId,i,data.subarray(0,i.bytes),c.signal));
 assert.equal(f.calls.includes('claim'),false);assert.equal(f.calls.includes('write-part'),false);
});
test('provider evidence is persisted even when request aborts immediately after acknowledgement',async()=>{
 const f=fixture(),c=new AbortController();
 const s={...f.store,async start(){c.abort();return {objectId,providerId};}};
 const api=createMultipartOrchestrator(f.repo,()=>s);
 assert.equal((await api.begin(scope,c.signal)).state,'uploading');
 assert.ok(f.calls.includes('record-start'));
});
test('private work projection rejects scope drift, forged progress and private extras',()=>{
 const w=envelope('start',progress('start_pending'));
 assert.deepEqual(parseMultipartWork(w),w);
 for(const bad of [{...w,target:{...target,sessionId:uid(99)}},{...w,providerId},{...w,finished:true},{...w,unexpected:'private'},{...w,progress:{...w.progress,confirmedBytes:1}},{...w,action:'finish'}])assert.throws(()=>parseMultipartWork(bad));
});
test('repository waits for commit, validates pinned binding and records facts without actor verification',async()=>{
 let lostCommit=false,wrongBinding=false,verified=0;const calls:string[]=[];
 const pool:TransferPool={async connect(){return {async query(sql,args){calls.push(sql);if(sql==='COMMIT'&&lostCommit){lostCommit=false;throw Error('lost commit');}
  if(sql.includes('attachment_bind_runtime'))return {rows:[{ready:true}]};
  if(sql.includes('tw_identity.service_multipart_begin_work('))return {rows:[{value:{...envelope('start',progress('start_pending')),fingerprint:wrongBinding?'b'.repeat(64):fingerprint}}]};
  if(sql.includes('tw_identity.service_multipart_record_evidence(')){assert.equal(args?.[0],sessionId);assert.equal(args?.[1],transferAttemptId);assert.equal(args?.[7],providerId);return {rows:[{value:progress('uploading')}]};}
  return {rows:[]};},release(){}};}};
 const repo=createMultipartRepository(pool,async()=>{verified++;return {principalId:uid(8),sessionId:uid(9)};},[{destinationId,mode:'talaworks_managed',fingerprint}]);
 lostCommit=true;await assert.rejects(repo.begin(scope));assert.ok(calls.includes('ROLLBACK'));
 wrongBinding=true;await assert.rejects(repo.begin(scope));wrongBinding=false;
 const work=await repo.begin(scope),before=verified;
 assert.equal((await repo.record(work,{kind:'start',providerId})).state,'uploading');
 assert.equal(verified,before);assert.equal(calls.filter(x=>x.includes('attachment_bind_runtime')).length,3);
});

import {createTransferBodyCollector} from '../src/storage/attachment-transfer.ts';

test('owned multipart bodies reject forged, cross-domain and replayed handles before status or claim',async()=>{
 const f=fixture();await f.api.begin(scope,sig());const i=intents[0],g={partNumber:i.partNumber,offset:i.offset,bytes:i.bytes};
 const source=Buffer.from(data.subarray(0,i.bytes)),collector=createMultipartBodyCollector(i.bytes);
 collector.append(source);const handle=collector.seal();source.fill(0);
 const cross=createTransferBodyCollector(i.bytes);cross.append(source);const foreign=cross.seal();
 const before=f.calls.length;
 for(const bad of [Object.freeze({}) as OwnedMultipartBody,foreign])await assert.rejects(f.api.uploadOwnedPart(scope,sessionId,g,bad,sig()));
 assert.equal(f.calls.length,before);
 assert.equal((await f.api.uploadOwnedPart(scope,sessionId,g,handle,sig())).confirmedParts,1);
 const after=f.calls.length;
 await assert.rejects(f.api.uploadOwnedPart(scope,sessionId,g,handle,sig()));assert.equal(f.calls.length,after);
 assert.equal(f.calls.filter(x=>x==='write-part').length,1);
});
test('ordinary multipart snapshots source and pins intent before asynchronous status',async()=>{
 const f=fixture();await f.api.begin(scope,sig());const i={...intents[0]},source=Buffer.from(data.subarray(0,i.bytes));
 let enter!:()=>void,release!:()=>void;const started=new Promise<void>(r=>{enter=r;}),hold=new Promise<void>(r=>{release=r;});
 const repo={...f.repo,async status(s:MultipartScope,id:string){enter();await hold;return f.repo.status(s,id);}};
 const store={...f.store,async uploadPart(t:Parameters<MultipartStore['uploadPart']>[0],r:Parameters<MultipartStore['uploadPart']>[1],intent:PartIntent,b:Uint8Array,signal:AbortSignal){
  assert.equal(createHash('sha256').update(b).digest('hex'),intents[0].sha256);assert.deepEqual(intent,intents[0]);return f.store.uploadPart(t,r,intent,b,signal);
 }};
 const api=createMultipartOrchestrator(repo,()=>store),pending=api.uploadPart(scope,sessionId,i,source,sig());await started;
 source.fill(0);i.sha256='a'.repeat(64);i.partNumber=2;release();
 assert.equal((await pending).confirmedParts,1);
});
test('owned part mismatch fails before claim and consumed handle cannot be retried',async()=>{
 const f=fixture();await f.api.begin(scope,sig());const i=intents[0],c=createMultipartBodyCollector(i.bytes);c.append(data.subarray(0,i.bytes));const h=c.seal();
 await assert.rejects(f.api.uploadOwnedPart(scope,sessionId,{partNumber:1,offset:1,bytes:i.bytes},h,sig()));
 assert.equal(f.calls.includes('claim'),false);await assert.rejects(f.api.uploadOwnedPart(scope,sessionId,{partNumber:1,offset:0,bytes:i.bytes},h,sig()));
});
