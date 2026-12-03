import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkflowUnknownAbsenceConfirmation as create,type WorkflowUnknownAbsenceRepository,type WorkflowUnknownAbsenceBinding} from '../src/workflow/workflow-attachment-unknown-absence.ts';
import type {WorkflowCleanupUnknownTarget} from '../src/workflow/workflow-attachment-cleanup-generation.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:1,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:6,stepRevision:2,submissionRevision:5};
const target:WorkflowCleanupUnknownTarget={scope,reservationId:u(9),fieldId:u(10),cleanupKey:u(11),transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed',fingerprint:'a'.repeat(64),objectId:u(14),generation:null,state:'removal_pending'};
const proof={state:'verified_namespace_absent',objectId:target.objectId,transferAttemptId:target.transferAttemptId};
const result={status:'verified_absent_without_generation',capacityReleased:false};
function fixture(t=target){
 const calls:string[]=[],abort=new AbortController();let durable:unknown=null,denied=false;
 const repo:WorkflowUnknownAbsenceRepository={async settledRemoval(s,r){calls.push('read');assert.deepEqual(s,scope);assert.equal(r,t.reservationId);if(denied)throw Error('denied');return {target:structuredClone(t),writeState:'settled_unknown'};},async recordUnknownAbsent(p){calls.push('record');assert.deepEqual(p,t);assert.ok(Object.isFrozen(p)&&Object.isFrozen(p.scope));durable={state:'verified_absent_without_generation',target:p};return durable;},async lookupUnknownAbsent(p){calls.push('lookup');assert.deepEqual(p,t);if(denied)throw Error('denied');return structuredClone(durable);}};
 const binding:WorkflowUnknownAbsenceBinding={destinationId:t.destinationId,mode:t.mode,fingerprint:t.fingerprint,store:{destinationId:t.destinationId,async verifyNamespaceAbsent(p){calls.push('verify');assert.deepEqual(p,t);assert.ok(Object.isFrozen(p));return structuredClone(proof);}}};
 return {calls,abort,repo,binding,durable:()=>durable,deny:()=>{denied=true;},run:()=>create(repo,binding).confirm(scope,t.reservationId,abort.signal)};
}
test('settled unknown generation namespace absence records distinct marker only for either binding',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const t={...target,mode},f=fixture(t);assert.deepEqual(await f.run(),result);assert.deepEqual(f.calls,['read','verify','read','record']);assert.deepEqual(f.durable(),{state:'verified_absent_without_generation',target:t});}
});
test('unsettled, denied, known generation, invalid binding or scope never reach proof',async()=>{
 for(const raw of [{target,writeState:'in_flight'},{target,writeState:'unknown'},{target:{...target,generation:'g'},writeState:'settled_unknown'},{target:{...target,transferAttemptId:null},writeState:'settled_unknown'},{target:{...target,fingerprint:'b'.repeat(64)},writeState:'settled_unknown'},{target:{...target,scope:{...scope,visitRevision:7}},writeState:'settled_unknown'},{target:{...target,filename:'private'},writeState:'settled_unknown'}]){const f=fixture();f.repo.settledRemoval=async()=>{f.calls.push('read');return raw;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read']);assert.equal(f.durable(),null);}
 const f=fixture();f.deny();await assert.rejects(f.run());assert.deepEqual(f.calls,['read']);
});
test('generic absence, incomplete proof, present versions and mismatched identity cannot record absence',async()=>{
 for(const raw of [null,[], 'verified_absent',{...proof,state:'empty_listing'},{...proof,state:'partial'},{...proof,state:'present'},{...proof,state:'unknown'},{...proof,objectId:u(99)},{...proof,transferAttemptId:u(99)},{...proof,generation:null}]){const f=fixture();f.binding.store.verifyNamespaceAbsent=async()=>{f.calls.push('verify');return raw;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read','verify']);assert.equal(f.durable(),null);}
});
test('fresh settlement and full identity recheck deny changes after proof',async()=>{
 for(const raw of [{target,writeState:'in_flight'},{target:{...target,cleanupKey:u(99)},writeState:'settled_unknown'},{target:{...target,scope:{...scope,submissionRevision:6}},writeState:'settled_unknown'}]){const f=fixture(),read=f.repo.settledRemoval;let n=0;f.repo.settledRemoval=async(s,r)=>{if(n++===0)return read(s,r);f.calls.push('read');return raw;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read','verify','read']);assert.equal(f.durable(),null);}
 const f=fixture(),verify=f.binding.store.verifyNamespaceAbsent;f.binding.store.verifyNamespaceAbsent=async(t,s)=>{const p=await verify(t,s);f.deny();return p;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read','verify','read']);
});
test('lost acknowledgement recovers only through authorized marker lookup; mismatches fail closed',async()=>{
 const f=fixture(),record=f.repo.recordUnknownAbsent;f.repo.recordUnknownAbsent=async(t)=>{await record(t);throw Error('lost');};const c=create(f.repo,f.binding);assert.equal(await c.recover(target,f.abort.signal),null);await assert.rejects(c.confirm(scope,target.reservationId,f.abort.signal));await assert.rejects(c.confirm(scope,target.reservationId,f.abort.signal));assert.deepEqual(await c.recover(target,f.abort.signal),result);f.deny();await assert.rejects(c.recover(target,f.abort.signal));assert.deepEqual(f.calls,['lookup','read','verify','read','record','lookup','lookup']);
 for(const ack of [{state:'verified_absent',target},{state:'verified_absent_without_generation',target:{...target,generation:'g'}},{state:'verified_absent_without_generation',target:{...target,cleanupKey:u(99)}},{state:'verified_absent_without_generation',target,capacityReleased:true}]){const g=fixture();g.repo.lookupUnknownAbsent=async()=>ack;await assert.rejects(create(g.repo,g.binding).recover(target,g.abort.signal));}
});
test('abort, compare conflict, or changed binding never confirms a new marker',async()=>{
 const f=fixture(),verify=f.binding.store.verifyNamespaceAbsent;f.binding.store.verifyNamespaceAbsent=async(t,s)=>{const p=await verify(t,s);f.abort.abort();return p;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read','verify']);assert.equal(f.durable(),null);
 const g=fixture();g.repo.recordUnknownAbsent=async()=>{g.calls.push('record');throw Error('conflict');};await assert.rejects(g.run());assert.equal(g.durable(),null);
 const h=fixture();h.binding.store={...h.binding.store,destinationId:u(99)};assert.throws(()=>create(h.repo,h.binding));
 const j=fixture(),c=create(j.repo,j.binding);const first=c.confirm(scope,target.reservationId,j.abort.signal);await assert.rejects(c.confirm(scope,target.reservationId,j.abort.signal));assert.deepEqual(await first,result);
});
