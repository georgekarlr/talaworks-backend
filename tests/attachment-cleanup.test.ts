import test from 'node:test';
import assert from 'node:assert/strict';
import {reconcileAttachmentRemoval,type CleanupRepository,type VerifiedRemovalStore} from '../src/storage/attachment-cleanup.ts';
const target={reservationId:'reservation',cleanupKey:'cleanup',destinationId:'destination',objectId:'object',generation:'immutable-generation'};
test('only verified absence permits durable capacity release',async()=>{
 for(const result of ['verified_absent','unknown'] as const){
  let released=0;
  const repo:CleanupRepository={async target(){return target;},async finish(t){assert.deepEqual(t,target);released++;}};
  const store:VerifiedRemovalStore={destinationId:target.destinationId,async removeAndVerifyAbsent(t){assert.deepEqual(t,target);return result;}};
  const work=reconcileAttachmentRemoval(target.reservationId,repo,()=>store);
  if(result==='verified_absent')assert.deepEqual(await work,{status:'released'});else await assert.rejects(work,/ATTACHMENT_CLEANUP_UNCONFIRMED/);
  assert.equal(released,result==='verified_absent'?1:0);
 }
});
test('wrong destination, mismatched reservation or aborted request never releases',async()=>{
 for(const kind of ['destination','reservation','abort']){
  let called=0;const c=new AbortController();if(kind==='abort')c.abort();
  const repo:CleanupRepository={async target(){return {...target,reservationId:kind==='reservation'?'other':target.reservationId};},async finish(){called++;}};
  const store:VerifiedRemovalStore={destinationId:kind==='destination'?'other':target.destinationId,async removeAndVerifyAbsent(){called++;return 'verified_absent';}};
  await assert.rejects(reconcileAttachmentRemoval(target.reservationId,repo,()=>store,c.signal));
  assert.equal(called,0);
 }
});
