import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createWorkflowAttachmentGenerationRecovery as create,type WorkflowGenerationRecoveryRepository,type WorkflowGenerationRecoveryBinding} from '../src/workflow/workflow-attachment-generation-recovery.ts';
import type {WorkflowTransferClaim} from '../src/workflow/workflow-attachment-transfer-contract.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:3,stepRevision:2,submissionRevision:4};
const bytes=Buffer.from('workflow bytes'),sha256=createHash('sha256').update(bytes).digest('hex');
const request={scope,fieldId:u(9),requestKey:u(10),bytes:bytes.length,mime:'application/pdf' as const,sha256};
const receipt={reservationId:u(11),submissionId:scope.submissionId,fieldId:request.fieldId,visitRevision:4,stepRevision:2,submissionRevision:5,bytes:bytes.length,mime:request.mime,expiresAt:10000,state:'reserved'};
const claim:WorkflowTransferClaim={scope:{...scope,visitRevision:4,submissionRevision:5},reservationId:receipt.reservationId,fieldId:request.fieldId,requestKey:request.requestKey,transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed',fingerprint:'a'.repeat(64),objectId:u(14),bytes:bytes.length,mime:request.mime,sha256,expiresAt:receipt.expiresAt,state:'claimed'};
const generation={objectId:claim.objectId,generation:'generation-1'};
function setup(mode=claim.mode){
 const c={...claim,mode},calls:string[]=[],abort=new AbortController();let clock=1,marked=false;
 const repo:WorkflowGenerationRecoveryRepository={async settledClaim(t){calls.push('status');assert.deepEqual(t,c);assert.ok(Object.isFrozen(t)&&Object.isFrozen(t.scope));return {claim:c,writeState:'settled_unknown'};},async recordRecoveredGeneration(t,ref){calls.push('marker');assert.deepEqual(t,c);assert.deepEqual(ref,generation);assert.ok(Object.isFrozen(ref));marked=true;return {...c,...ref,state:'stored'};}};
 const binding:WorkflowGenerationRecoveryBinding={destinationId:c.destinationId,mode,fingerprint:c.fingerprint,store:{destinationId:c.destinationId,async discover(t){calls.push('discover');assert.deepEqual(t,c);return {...generation,state:'unique_verified_generation'};},reader(ref){calls.push('reader');assert.deepEqual(ref,generation);return {async *read(){yield bytes;}};}}};
 const factory=()=>create(repo,binding,()=>clock);
 return {repo,binding,c,calls,abort,expire:()=>{clock=receipt.expiresAt;},marked:()=>marked,factory,run:()=>factory()(request,receipt,c,abort.signal)};
}
test('positive settled generation recovery verifies content before recording only a stored marker',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const s=setup(mode);assert.deepEqual(await s.run(),{status:'stored',capacityReleased:false});assert.deepEqual(s.calls,['status','discover','reader','status','marker']);assert.ok(s.marked());}
});
test('unsettled or changed claim and denied authorization cannot discover storage',async()=>{
 for(const raw of [{claim,writeState:'in_flight'},{claim,writeState:'unknown'},{claim:{...claim,transferAttemptId:u(99)},writeState:'settled_unknown'},{claim,writeState:'settled_unknown',extra:true}]){const s=setup();s.repo.settledClaim=async()=>raw;await assert.rejects(s.run());assert.deepEqual(s.calls,[]);}
 const s=setup();s.repo.settledClaim=async()=>{throw Error('denied');};await assert.rejects(s.run());assert.deepEqual(s.calls,[]);
});
test('absent, ambiguous, malformed or foreign discoveries do not read or record',async()=>{
 for(const raw of [null,{state:'absent'},{...generation,state:'ambiguous'},{...generation,state:'unique_verified_generation',objectId:u(99)},{...generation,state:'unique_verified_generation',generation:''},{...generation,state:'unique_verified_generation',filename:'private'}]){const s=setup();s.binding.store.discover=async()=>{s.calls.push('discover');return raw;};await assert.rejects(s.run());assert.deepEqual(s.calls,['status','discover']);assert.equal(s.marked(),false);}
});
test('content mismatch or expired/aborted discovery prevents marker',async()=>{
 const corrupt=setup();corrupt.binding.store.reader=()=>({async *read(){yield Buffer.alloc(bytes.length);}});await assert.rejects(corrupt.run());assert.equal(corrupt.marked(),false);
 for(const action of ['expire','abort'] as const){const s=setup();s.binding.store.discover=async()=>{if(action==='expire')s.expire();else s.abort.abort();return {...generation,state:'unique_verified_generation'};};await assert.rejects(s.run());assert.deepEqual(s.calls,['status']);assert.equal(s.marked(),false);}
});
test('second authorization drift or atomic compare failure leaves result unconfirmed',async()=>{
 const s=setup();let n=0;const status=s.repo.settledClaim;s.repo.settledClaim=async t=>++n===1?status(t):{claim:{...claim,fingerprint:'b'.repeat(64)},writeState:'settled_unknown'};await assert.rejects(s.run());assert.deepEqual(s.calls,['status','discover','reader']);assert.equal(s.marked(),false);
 const race=setup();race.repo.recordRecoveredGeneration=async()=>{race.calls.push('marker');throw Error('freeze');};await assert.rejects(race.run());assert.deepEqual(race.calls,['status','discover','reader','status','marker']);assert.equal(race.marked(),false);
});
test('lost or conflicting marker response does not retry; mismatched binding fails before repository',async()=>{
 for(const kind of ['lost','changed'] as const){const s=setup(),record=s.repo.recordRecoveredGeneration;s.repo.recordRecoveredGeneration=async(t,ref)=>{const result=await record(t,ref);if(kind==='lost')throw Error('lost acknowledgement');return {...result as object,generation:'other'};};const run=s.factory();await assert.rejects(run(request,receipt,s.c,s.abort.signal));await assert.rejects(run(request,receipt,s.c,s.abort.signal));assert.ok(s.marked());assert.deepEqual(s.calls,['status','discover','reader','status','marker']);}
 const s=setup();s.binding.fingerprint='b'.repeat(64);await assert.rejects(s.run());assert.deepEqual(s.calls,[]);
});
