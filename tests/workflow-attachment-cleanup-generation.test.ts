import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkflowCleanupGenerationRecovery as create,type WorkflowCleanupGenerationRepository,type WorkflowCleanupGenerationBinding,type WorkflowCleanupUnknownTarget} from '../src/workflow/workflow-attachment-cleanup-generation.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:1,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:6,stepRevision:2,submissionRevision:5};
const target:WorkflowCleanupUnknownTarget={scope,reservationId:u(9),fieldId:u(10),cleanupKey:u(11),transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed',fingerprint:'a'.repeat(64),objectId:u(14),generation:null,state:'removal_pending'};
const discovered={state:'unique_verified_generation',objectId:target.objectId,transferAttemptId:target.transferAttemptId,generation:'gen-1'};
const success={status:'removal_pending',generationRecovered:true,capacityReleased:false};
function fixture(t=target){
 const calls:string[]=[],abort=new AbortController();let marker:unknown=null;
 const repo:WorkflowCleanupGenerationRepository={async settledRemoval(s,r){calls.push('read');assert.deepEqual(s,scope);assert.equal(r,t.reservationId);return {target:structuredClone(t),writeState:'settled_unknown'};},async recordCleanupGeneration(p,g){calls.push('record');assert.deepEqual(p,t);assert.ok(Object.isFrozen(p)&&Object.isFrozen(p.scope));assert.equal(g,'gen-1');marker={...p,generation:g};return marker;}};
 const binding:WorkflowCleanupGenerationBinding={destinationId:t.destinationId,mode:t.mode,fingerprint:t.fingerprint,store:{destinationId:t.destinationId,async discoverForRemoval(p){calls.push('discover');assert.deepEqual(p,t);assert.ok(Object.isFrozen(p));return structuredClone(discovered);}}};
 return {calls,abort,repo,binding,marker:()=>marker,run:()=>create(repo,binding)(scope,t.reservationId,abort.signal)};
}
test('settled removal discovery records only a known generation for managed and BYOS',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const t={...target,mode},f=fixture(t);assert.deepEqual(await f.run(),success);assert.deepEqual(f.calls,['read','discover','read','record']);assert.deepEqual(f.marker(),{...t,generation:'gen-1'});}
});
test('unknown, unsettled, denied or malformed removal targets fail before discovery',async()=>{
 for(const raw of [{target,writeState:'unknown'},{target,writeState:'in_flight'},{target:{...target,transferAttemptId:null},writeState:'settled_unknown'},{target:{...target,generation:'gen-1'},writeState:'settled_unknown'},{target:{...target,state:'committed'},writeState:'settled_unknown'},{target:{...target,scope:{...scope,visitRevision:7}},writeState:'settled_unknown'},{target:{...target,filename:'private'},writeState:'settled_unknown'},{target:{...target,fingerprint:'b'.repeat(64)},writeState:'settled_unknown'}]){
  const f=fixture();f.repo.settledRemoval=async()=>{f.calls.push('read');return raw;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read']);assert.equal(f.marker(),null);
 }
 const f=fixture();f.repo.settledRemoval=async()=>{throw Error('denied');};await assert.rejects(f.run());assert.deepEqual(f.calls,[]);
});
test('absent, partial, foreign or ambiguous discovery does not establish absence or release',async()=>{
 for(const evidence of [null,{...discovered,state:'absent'},{...discovered,state:'ambiguous'},{...discovered,state:'partial'},{...discovered,objectId:u(99)},{...discovered,transferAttemptId:u(99)},{...discovered,generation:''},{...discovered,extra:true}]){
  const f=fixture();f.binding.store.discoverForRemoval=async()=>{f.calls.push('discover');return evidence;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read','discover']);assert.equal(f.marker(),null);
 }
});
test('second authorization and full target check reject fence or scope drift',async()=>{
 for(const changed of [{target,writeState:'in_flight'},{target:{...target,cleanupKey:u(99)},writeState:'settled_unknown'},{target:{...target,scope:{...scope,submissionRevision:6}},writeState:'settled_unknown'}]){
  const f=fixture(),read=f.repo.settledRemoval;let n=0;f.repo.settledRemoval=async(s,r)=>{if(n++===0)return read(s,r);f.calls.push('read');return changed;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read','discover','read']);assert.equal(f.marker(),null);
 }
});
test('compare conflict, lost response and conflicting marker remain unconfirmed without retries',async()=>{
 for(const kind of ['conflict','lost','mismatch'] as const){const f=fixture(),record=f.repo.recordCleanupGeneration;f.repo.recordCleanupGeneration=async(t,g)=>{if(kind==='conflict'){f.calls.push('record');throw Error('conflict');}const marker=await record(t,g);if(kind==='lost')throw Error('lost');return {...marker as object,generation:'different'};};const recover=create(f.repo,f.binding);await assert.rejects(recover(scope,target.reservationId,f.abort.signal));await assert.rejects(recover(scope,target.reservationId,f.abort.signal));assert.deepEqual(f.calls,['read','discover','read','record']);assert.equal(f.marker()===null,kind==='conflict');}
});
test('cancellation and binding mismatch prevent marker writes; single operation only',async()=>{
 const f=fixture(),discover=f.binding.store.discoverForRemoval;f.binding.store.discoverForRemoval=async(t,s)=>{const v=await discover(t,s);f.abort.abort();return v;};await assert.rejects(f.run());assert.deepEqual(f.calls,['read','discover']);assert.equal(f.marker(),null);
 const g=fixture();const recover=create(g.repo,g.binding);const a=recover(scope,target.reservationId,g.abort.signal);await assert.rejects(recover(scope,target.reservationId,g.abort.signal));assert.deepEqual(await a,success);
 const h=fixture();h.binding.store={...h.binding.store,destinationId:u(99)};assert.throws(()=>create(h.repo,h.binding));
});
