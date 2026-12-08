import test from 'node:test';
import assert from 'node:assert/strict';
import {planMultipart,partGeometry,type MultipartProgress} from '../src/storage/multipart-contract.ts';
import {parseRecoveryWork,recoverMultipartOperation,releaseMultipartCapacity,type RecoveryWork,type MultipartRecoveryRepository} from '../src/storage/multipart-recovery.ts';
import {createHttpMultipartCleanupRepository,createHttpMultipartRecoveryRepository} from '../src/storage/http-multipart-cleanup-repository.ts';
import type {MultipartCleanupHttpOperation} from '../src/storage/attachment-http-identity.ts';
import type {CleanupWork} from '../src/storage/multipart-cleanup.ts';
import type {createB2MultipartCleanupStore} from '../src/storage/b2-multipart-cleanup-store.ts';

const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const destinationId=uid(1),sessionId=uid(2),objectId=uid(3),transferAttemptId=uid(4),cleanupKey=uid(5),partAttemptId=uid(6),providerId='fixture-generation',fingerprint='a'.repeat(64);
const g=planMultipart(5000001),target={...g,destinationId,sessionId,objectId,sha256:'b'.repeat(64),expiresAt:1};
const intent={...partGeometry(g,1),sha1:'c'.repeat(40),sha256:'d'.repeat(64)};
const work:CleanupWork={action:'recovery_required',cleanupKind:null,cleanupKey:null,providerId,transferAttemptId,fingerprint,mode:'talaworks_managed',target};
const confirmed:CleanupWork={...work,action:'confirmed',cleanupKind:'cancel',cleanupKey};
const receipt={sessionId,released:true as const,bytes:g.bytes,revision:4};
function recover(kind:RecoveryWork['kind']):RecoveryWork{
 return {kind,work:kind==='start'?{...work,providerId:null}:work,partAttemptId:kind==='part'?partAttemptId:null,intent:kind==='part'?intent:null};
}
function progress(kind:RecoveryWork['kind']):MultipartProgress{
 const count=kind==='finish'?g.partCount:kind==='part'?1:0;
 return {...g,sessionId,state:kind==='finish'?'finalize_pending':'uploading',confirmedParts:count,confirmedBytes:Math.min(g.bytes,count*g.partBytes),pendingPart:null};
}
const sig=()=>new AbortController().signal;

const binding={destinationId,fingerprint,mode:'talaworks_managed' as const};
function fixture(){
 const calls:{op:MultipartCleanupHttpOperation;args:Record<string,unknown>}[]=[];let raw:unknown;
 const client={async multipartCleanup(op:MultipartCleanupHttpOperation,args:Record<string,unknown>){calls.push({op,args});return raw;}};
 return {calls,cleanup:createHttpMultipartCleanupRepository(client,binding),recovery:createHttpMultipartRecoveryRepository(client,binding),set:(v:unknown)=>{raw=v;}};
}
test('maps exact cleanup begin, durable absence and separate release',async()=>{
 const f=fixture(),pending={...confirmed,action:'cancel' as const},scope={p_session:sessionId,p_destination:destinationId,p_fingerprint:fingerprint,p_mode:binding.mode};
 f.set(pending);assert.deepEqual(await f.cleanup.begin(sessionId),pending);
 f.set(confirmed);assert.deepEqual(await f.cleanup.recordAbsent(pending),confirmed);
 f.set(receipt);assert.deepEqual(await f.recovery.release(confirmed),receipt);
 const evidence={...scope,p_key:cleanupKey,p_attempt:transferAttemptId,p_object:objectId,p_provider:providerId,p_kind:'cancel'};
 assert.deepEqual(f.calls,[{op:'begin',args:scope},{op:'absent',args:evidence},{op:'release',args:evidence}]);
});
test('recovers only exact start, part or finish evidence',async()=>{
 for(const kind of ['start','part','finish'] as const){
  const f=fixture(),r=recover(kind);f.set(r);assert.deepEqual(await f.recovery.target(sessionId),r);
  f.set(progress(kind));assert.deepEqual(await f.recovery.record(r,providerId),progress(kind));
  assert.equal(f.calls[1].op,'recordRecovered');assert.equal(f.calls[1].args.p_kind,kind);assert.equal(f.calls[1].args.p_part_attempt,r.partAttemptId);assert.equal(f.calls[1].args.p_object,objectId);
 }
});
test('rejects invalid scope and premature release without RPC',async()=>{
 const f=fixture();await assert.rejects(f.recovery.release(work));await assert.rejects(f.cleanup.recordAbsent(work));await assert.rejects(f.recovery.record(recover('none'),providerId));await assert.rejects(f.recovery.record(recover('part'),'foreign'));assert.equal(f.calls.length,0);
 f.set({...confirmed,fingerprint:'f'.repeat(64)});await assert.rejects(f.cleanup.begin(sessionId));
 f.set({...receipt,bytes:g.bytes+1});await assert.rejects(f.recovery.release(confirmed));
});
