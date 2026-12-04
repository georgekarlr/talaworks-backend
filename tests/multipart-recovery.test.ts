import test from 'node:test';
import assert from 'node:assert/strict';
import {planMultipart,partGeometry,type MultipartProgress} from '../src/storage/multipart-contract.ts';
import {parseRecoveryWork,recoverMultipartOperation,releaseMultipartCapacity,type RecoveryWork,type MultipartRecoveryRepository} from '../src/storage/multipart-recovery.ts';
import {createMultipartRecoveryRepository} from '../src/storage/multipart-recovery-repository.ts';
import type {CleanupWork} from '../src/storage/multipart-cleanup.ts';
import type {createB2MultipartCleanupStore} from '../src/storage/b2-multipart-cleanup-store.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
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
function fixture(kind:RecoveryWork['kind']){
 const calls:string[]=[];const r=recover(kind);
 const repo:MultipartRecoveryRepository={async target(){calls.push('target');return r;},async record(w,id){calls.push('record');assert.deepEqual(w,r);assert.equal(id,providerId);return progress(kind);},async release(){calls.push('release');return receipt;}};
 const store:ReturnType<typeof createB2MultipartCleanupStore>={destinationId,async inspect(){calls.push('inspect');return {state:kind==='finish'?'finished':'unfinished',providerId};},async recoverPart(){calls.push('part');return intent;},async remove(){calls.push('unexpected remove');return 'unknown';},async verifyAbsent(){calls.push('unexpected verify');return 'unknown';}};
 return {repo,store,calls};
}
test('operator recovery records one positive fact without any provider mutation',async()=>{
 for(const kind of ['start','part','finish','none'] as const){
  const f=fixture(kind),result=await recoverMultipartOperation(sessionId,f.repo,f.store,sig());
  assert.equal(result.status,kind==='none'?'no_pending_operation':'recovered');
  assert.deepEqual(f.calls,kind==='none'?['target']:['target',kind==='part'?'part':'inspect','record']);
 }
});
test('absence, mismatched part evidence and wrong destination cannot authorize recovery',async()=>{
 const a=fixture('start');a.store.inspect=async()=>({state:'absent',providerId:null});
 await assert.rejects(recoverMultipartOperation(sessionId,a.repo,a.store,sig()));
 const b=fixture('part');b.store.recoverPart=async()=>({...intent,sha1:'0'.repeat(40)});
 await assert.rejects(recoverMultipartOperation(sessionId,b.repo,b.store,sig()));
 const c=fixture('finish');c.store.inspect=async()=>({state:'finished',providerId:'foreign'});
 await assert.rejects(recoverMultipartOperation(sessionId,c.repo,c.store,sig()));
 const d=fixture('start');d.store.destinationId=uid(99);await assert.rejects(recoverMultipartOperation(sessionId,d.repo,d.store,sig()));
 for(const f of [a,b,c,d])assert.equal(f.calls.includes('record'),false);
});
test('release needs confirmed work and exact receipt; no provider access or retry',async()=>{
 const f=fixture('none');await assert.rejects(releaseMultipartCapacity(work,f.repo));
 assert.deepEqual(await releaseMultipartCapacity(confirmed,f.repo),receipt);
 f.repo.release=async()=>({...receipt,bytes:g.bytes+1});await assert.rejects(releaseMultipartCapacity(confirmed,f.repo));
 assert.deepEqual(f.calls,['release']);
});
test('strict recovery target denies inconsistent intent and private extras',()=>{
 for(const bad of [{...recover('part'),partAttemptId:null},{...recover('start'),work},{...recover('part'),intent:{...intent,offset:1}},{...recover('none'),intent},{...recover('finish'),extra:true}])assert.throws(()=>parseRecoveryWork(bad));
});
test('repository pins cleanup binding and validates release before acknowledged commit',async()=>{
 let lost=true,wrong=false;const calls:string[]=[];
 const pool:TransferPool={async connect(){return {async query(sql,args){calls.push(sql);
  if(sql==='COMMIT'&&lost){lost=false;throw Error('unknown commit');}
  if(sql.includes('tw_identity.worker_multipart_recovery_target('))return {rows:[{value:{...recover('part'),work:{...work,fingerprint:wrong?'e'.repeat(64):fingerprint}}}]};
  if(sql.includes('tw_identity.worker_multipart_record_recovered(')){assert.equal(args?.[8],partAttemptId);assert.equal(args?.[12],intent.sha256);return {rows:[{value:progress('part')}]};}
  if(sql.includes('tw_identity.worker_multipart_release_capacity(')){assert.deepEqual(args,[sessionId,cleanupKey,transferAttemptId,objectId,destinationId,fingerprint,'talaworks_managed',providerId,'cancel']);return {rows:[{value:receipt}]};}
  return {rows:[]};},release(){}};}};
 const repo=createMultipartRecoveryRepository(pool,{destinationId,fingerprint,mode:'talaworks_managed'});
 await assert.rejects(repo.release(confirmed));assert.ok(calls.includes('ROLLBACK'));
 wrong=true;await assert.rejects(repo.target(sessionId));wrong=false;
 const r=await repo.target(sessionId);assert.deepEqual(await repo.record(r,providerId),progress('part'));
 assert.deepEqual(await repo.release(confirmed),receipt);assert.ok(calls.includes('SET LOCAL ROLE tw_attachment_cleanup'));
});
