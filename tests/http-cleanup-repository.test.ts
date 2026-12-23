import test from 'node:test';
import assert from 'node:assert/strict';
import {createHttpCleanupRepository} from '../src/storage/http-cleanup-repository.ts';
import {reconcileAttachmentRemoval} from '../src/storage/attachment-cleanup.ts';
import type {CleanupHttpOperation} from '../src/storage/attachment-http-identity.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const binding={destinationId:uid(1),fingerprint:'a'.repeat(64),mode:'talaworks_managed' as const};
const target={reservationId:uid(2),cleanupKey:uid(3),destinationId:uid(1),objectId:uid(4),generation:'fixture-generation'};
function fixture(kind:'applicant'|'output'='applicant',raw:unknown=target,finish:unknown=true){
 const calls:{op:CleanupHttpOperation;args:Record<string,unknown>}[]=[];
 const repo=createHttpCleanupRepository({async cleanup(op,args){calls.push({op,args});return op.endsWith('Target')?raw:finish;}},binding,kind);
 return {repo,calls};
}
test('single cleanup calls only the selected domain with exact binding and verified absence',async()=>{
 for(const kind of ['applicant','output'] as const){
  const f=fixture(kind),scope={p_destination:binding.destinationId,p_fingerprint:binding.fingerprint,p_mode:binding.mode};let verified=false;
  assert.deepEqual(await reconcileAttachmentRemoval(target.reservationId,f.repo,()=>({destinationId:binding.destinationId,async removeAndVerifyAbsent(t){assert.deepEqual(t,target);assert.ok(Object.isFrozen(t));verified=true;return 'verified_absent';}})),{status:'released'});
  assert.equal(verified,true);
  assert.deepEqual(f.calls,[{op:kind+'Target',args:{...scope,p_res:target.reservationId}},{op:kind+'Finish',args:{...scope,p_res:target.reservationId,p_key:target.cleanupKey,p_object:target.objectId,p_generation:target.generation}}]);
 }
});
test('uncertain absence never releases capacity',async()=>{
 const f=fixture();await assert.rejects(reconcileAttachmentRemoval(target.reservationId,f.repo,()=>({destinationId:binding.destinationId,async removeAndVerifyAbsent(){return 'unknown';}})));assert.equal(f.calls.length,1);
});
test('wrong target, binding and generation fail closed',async()=>{
 for(const raw of [null,{...target,destinationId:uid(9)},{...target,reservationId:uid(9)},{...target,filename:'hidden'}]){const f=fixture('applicant',raw);await assert.rejects(f.repo.target(target.reservationId));}
 const f=fixture();await assert.rejects(f.repo.finish(target));assert.equal(f.calls.length,0);
 const t=await f.repo.target(target.reservationId);await assert.rejects(f.repo.finish({...t,generation:'other'}));assert.equal(f.calls.length,1);
});
test('uncertain finish is not automatically retried',async()=>{
 const f=fixture('output',target,false),t=await f.repo.target(target.reservationId);await assert.rejects(f.repo.finish(t));await assert.rejects(f.repo.finish(t));assert.equal(f.calls.length,2);
});
