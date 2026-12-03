import test from 'node:test';
import assert from 'node:assert/strict';
import {createMultipartCleanupCoordinator} from '../src/storage/multipart-cleanup-coordinator.ts';
import {planMultipart,partGeometry} from '../src/storage/multipart-contract.ts';
import type {CleanupWork,MultipartCleanupRepository} from '../src/storage/multipart-cleanup.ts';
import type {MultipartRecoveryRepository} from '../src/storage/multipart-recovery.ts';
import type {createB2MultipartCleanupStore} from '../src/storage/b2-multipart-cleanup-store.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const destinationId=uid(1),sessionId=uid(2),objectId=uid(3),transferAttemptId=uid(4),cleanupKey=uid(5),providerId='fixture-generation',fingerprint='a'.repeat(64);
const g=planMultipart(5000001),target={...g,destinationId,sessionId,objectId,sha256:'b'.repeat(64),expiresAt:1};
const intent={...partGeometry(g,1),sha1:'c'.repeat(40),sha256:'d'.repeat(64)};
const binding={destinationId,fingerprint,mode:'talaworks_managed' as const};
const receipt={sessionId,bytes:g.bytes,released:true as const,revision:4};
const sig=()=>new AbortController().signal;
function fixture(kind:'delete'|'cancel'|'recovery_required'='delete'){
 const calls:string[]=[];let state:CleanupWork['action']=kind,removed=false,released=false;
 let loseRemoval=false,loseRelease=false,loseBegin=false,wrong=false,wrongSaved=false,wrongReceipt=false,wrongRecovery=false,absentRecovery=false,abort:AbortController|undefined;
 const base:CleanupWork={mode:binding.mode,fingerprint:binding.fingerprint,target,transferAttemptId,providerId,action:kind,cleanupKey:kind==='recovery_required'?null:cleanupKey,cleanupKind:kind==='recovery_required'?null:kind};
 const cleanup:MultipartCleanupRepository={async begin(){calls.push('begin');const w={...base,action:state,fingerprint:wrong?'e'.repeat(64):fingerprint};if(state==='delete'||state==='cancel')state='verify_absence';if(loseBegin){loseBegin=false;throw Error('unknown freeze');}return w;},async recordAbsent(w){calls.push('record');if(wrongSaved)return {...w,action:'confirmed',providerId:'other'};state='confirmed';abort?.abort();return {...w,action:'confirmed'};}};
 const recovery:MultipartRecoveryRepository={async target(){calls.push('target');return {kind:'part',work:{...base,target:{...target,objectId:wrongRecovery?uid(99):objectId}},partAttemptId:uid(6),intent};},async record(){calls.push('recover');return {...g,sessionId,state:'uploading',confirmedParts:1,confirmedBytes:g.partBytes,pendingPart:null};},async release(w){calls.push('release');assert.equal(w.action,'confirmed');if(wrongReceipt)return {...receipt,bytes:g.bytes+1};if(!released){released=true;calls.push('charge-freed');}if(loseRelease){loseRelease=false;throw Error('lost release');}return receipt;}};
 const store:ReturnType<typeof createB2MultipartCleanupStore>={destinationId,async inspect(){calls.push('inspect');return {state:'absent',providerId:null};},async recoverPart(){calls.push('part');if(absentRecovery)throw Error('missing part');return intent;},async remove(t,id,k){calls.push('remove:'+k);assert.deepEqual(t,target);assert.equal(id,providerId);removed=true;return loseRemoval?'unknown':'verified_absent';},async verifyAbsent(){calls.push('verify');return removed?'verified_absent':'unknown';}};
 return {run:createMultipartCleanupCoordinator(binding,cleanup,recovery,store),calls,cleanup,store,loseRemoval:()=>{loseRemoval=true;},loseRelease:()=>{loseRelease=true;},loseBegin:()=>{loseBegin=true;},wrong:()=>{wrong=true;},wrongSaved:()=>{wrongSaved=true;},wrongReceipt:()=>{wrongReceipt=true;},wrongRecovery:()=>{wrongRecovery=true;},absentRecovery:()=>{absentRecovery=true;},abortAfterRecord:(c:AbortController)=>{abort=c;}};
}
test('cancel and exact committed deletion both require durable absence before release',async()=>{
 for(const kind of ['delete','cancel'] as const){const f=fixture(kind);assert.deepEqual(await f.run(sessionId,sig()),{status:'released',capacityReleased:true,receipt});assert.deepEqual(f.calls,['begin','remove:'+kind,'record','release','charge-freed']);}
});
test('lost deletion response uses verification only on explicit retry',async()=>{
 const f=fixture();f.loseRemoval();await assert.rejects(f.run(sessionId,sig()));assert.deepEqual(f.calls,['begin','remove:delete']);
 assert.equal((await f.run(sessionId,sig())).status,'released');assert.deepEqual(f.calls,['begin','remove:delete','begin','verify','record','release','charge-freed']);
});
test('lost capacity release response replays confirmed receipt without provider access',async()=>{
 const f=fixture();f.loseRelease();await assert.rejects(f.run(sessionId,sig()));assert.equal((await f.run(sessionId,sig())).status,'released');assert.deepEqual(f.calls,['begin','remove:delete','record','release','charge-freed','begin','release']);
});
test('uncertain freeze, foreign scope, corrupt absence or corrupt receipt fails closed',async()=>{
 for(const fault of ['loseBegin','wrong','wrongSaved','wrongReceipt'] as const){const f=fixture();f[fault]();await assert.rejects(f.run(sessionId,sig()));assert.equal(f.calls.includes('charge-freed'),false);if(fault==='loseBegin'||fault==='wrong')assert.deepEqual(f.calls,['begin']);if(fault==='wrongSaved')assert.equal(f.calls.includes('release'),false);}
});
test('positive recovery records one fact only; mismatched or absent evidence cannot release',async()=>{
 const f=fixture('recovery_required');assert.deepEqual(await f.run(sessionId,sig()),{status:'recovered',capacityReleased:false});assert.deepEqual(f.calls,['begin','target','part','recover']);
 for(const fault of ['wrongRecovery','absentRecovery'] as const){const x=fixture('recovery_required');x[fault]();await assert.rejects(x.run(sessionId,sig()));assert.equal(x.calls.includes('recover'),false);assert.equal(x.calls.includes('release'),false);}
});
test('abort after verified absence persists marker but defers capacity release',async()=>{
 const f=fixture(),c=new AbortController();f.abortAfterRecord(c);assert.deepEqual(await f.run(sessionId,c.signal),{status:'verified_absent',capacityReleased:false});assert.deepEqual(f.calls,['begin','remove:delete','record']);assert.equal((await f.run(sessionId,sig())).status,'released');assert.deepEqual(f.calls,['begin','remove:delete','record','begin','release','charge-freed']);
});
test('single coordinator rejects concurrent work and releases its guard after failure',async()=>{
 const f=fixture();const first=f.run(sessionId,sig());await assert.rejects(f.run(sessionId,sig()));assert.equal((await first).status,'released');assert.equal((await f.run(sessionId,sig())).status,'released');assert.equal(f.calls.filter(x=>x==='remove:delete').length,1);
});
