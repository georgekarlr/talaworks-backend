import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkflowAttachmentAbsenceConfirmation as create,type WorkflowAbsenceBinding,type WorkflowAbsenceRepository,type WorkflowAbsenceTarget} from '../src/workflow/workflow-attachment-absence.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:1,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:6,stepRevision:2,submissionRevision:5};
const pending={scope,reservationId:u(9),fieldId:u(10),cleanupKey:u(11),transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed' as const,fingerprint:'a'.repeat(64),objectId:u(14),generation:'gen-1',state:'removal_pending' as const};
function setup(overrides:Partial<WorkflowAbsenceRepository>={},bindingOverrides:Partial<WorkflowAbsenceBinding>={}){
 const calls:string[]=[],controller=new AbortController();
 const repo:WorkflowAbsenceRepository={async target(s,r){calls.push('target');assert.deepEqual(s,scope);assert.equal(r,pending.reservationId);return structuredClone(pending);},async recordVerifiedAbsent(t){calls.push('record');assert.deepEqual(t,pending);assert.ok(Object.isFrozen(t)&&Object.isFrozen(t.scope));return {state:'verified_absent',target:t};},...overrides};
 const binding:WorkflowAbsenceBinding={destinationId:pending.destinationId,mode:pending.mode,fingerprint:pending.fingerprint,store:{destinationId:pending.destinationId,async verifyAbsent(ref){calls.push('verify');assert.deepEqual(ref,{objectId:pending.objectId,generation:pending.generation});assert.ok(Object.isFrozen(ref));return 'verified_absent';}},...bindingOverrides};
 return {calls,controller,repo,binding,run:()=>create(repo,binding)(scope,pending.reservationId,controller.signal)};
}
test('positive absence records the exact pinned marker, never releases capacity',async()=>{
 const s=setup();assert.deepEqual(await s.run(),{status:'verified_absent',capacityReleased:false});assert.deepEqual(s.calls,['target','verify','record']);
 const byos=setup({async target(){return {...pending,mode:'byos'};},async recordVerifiedAbsent(t){assert.equal(t.mode,'byos');return {state:'verified_absent',target:t};}},{mode:'byos'});
 assert.equal((await byos.run()).capacityReleased,false);
});
test('malformed, stale, unknown-generation and unbound targets never reach provider',async()=>{
 for(const raw of [{...pending,scope:{...scope,visitRevision:7}},{...pending,generation:null},{...pending,mode:'byos'},{...pending,fingerprint:'b'.repeat(64)},{...pending,destinationId:u(99)},{...pending,state:'committed'},{...pending,filename:'private'},{...pending,reservationId:u(99)}]){
  const s=setup({async target(){return raw;}});await assert.rejects(s.run());assert.deepEqual(s.calls,[]);
 }
 const s=setup({async target(){throw Error('denied');}});await assert.rejects(s.run());assert.deepEqual(s.calls,[]);
});
test('unknown proof, provider error and abort never record absence',async()=>{
 for(const kind of ['unknown','throw','abort'] as const){
  const s=setup();s.binding.store.verifyAbsent=async()=>{s.calls.push('verify');if(kind==='throw')throw Error('timeout');if(kind==='abort')s.controller.abort();return kind==='unknown'?'unknown':'verified_absent';};
  await assert.rejects(s.run());assert.deepEqual(s.calls,['target','verify']);
 }
});
test('conflicting or lost marker acknowledgement fails closed without automatic retry',async()=>{
 for(const kind of ['changed','lost','extra','wrong_state'] as const){
  const s=setup({async recordVerifiedAbsent(t){s.calls.push('record');if(kind==='lost')throw Error('lost response');return {state:kind==='wrong_state'?'released':'verified_absent',target:kind==='changed'?{...t,cleanupKey:u(99)}:t,...(kind==='extra'?{capacityReleased:true}:{})};}});
  const confirm=create(s.repo,s.binding);await assert.rejects(confirm(scope,pending.reservationId,s.controller.signal));await assert.rejects(confirm(scope,pending.reservationId,s.controller.signal));assert.deepEqual(s.calls,['target','verify','record']);
 }
});
test('single operation and immutable binding snapshot prevent repeated or redirected proof',async()=>{
 const s=setup();const confirm=create(s.repo,s.binding);s.binding.destinationId=u(99);s.binding.fingerprint='b'.repeat(64);
 const a=confirm(scope,pending.reservationId,s.controller.signal),b=confirm(scope,pending.reservationId,s.controller.signal);await assert.rejects(b);assert.equal((await a).capacityReleased,false);assert.deepEqual(s.calls,['target','verify','record']);
 const invalid=setup();invalid.binding.store={...invalid.binding.store,destinationId:u(99)};assert.throws(()=>create(invalid.repo,invalid.binding));
});
