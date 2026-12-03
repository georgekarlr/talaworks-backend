import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkflowUnknownAttachmentRelease as create,type WorkflowUnknownReleaseRepository} from '../src/workflow/workflow-attachment-unknown-release.ts';
import {createWorkflowUnknownAbsenceConfirmation} from '../src/workflow/workflow-attachment-unknown-absence.ts';
import type {WorkflowCleanupUnknownTarget} from '../src/workflow/workflow-attachment-cleanup-generation.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:1,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:6,stepRevision:2,submissionRevision:5};
const target:WorkflowCleanupUnknownTarget={scope,reservationId:u(9),fieldId:u(10),cleanupKey:u(11),transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed',fingerprint:'a'.repeat(64),objectId:u(14),generation:null,state:'removal_pending'};
const receipt={reservationId:target.reservationId,submissionId:scope.submissionId,fieldId:target.fieldId,visitRevision:7,stepRevision:2,submissionRevision:6,state:'released'};
const signal=new AbortController().signal;
function fixture(t=target){
 const calls:string[]=[];let marker:unknown=null,durable:unknown=null,charge=100,writes=0,denied=false,conflict=false,lose=false;
 const repo:WorkflowUnknownReleaseRepository={async lookupUnknownReleased(p){calls.push('lookup');assert.deepEqual(p,t);if(denied)throw Error('denied');return structuredClone(durable);},async lookupUnknownAbsent(p){calls.push('marker');assert.deepEqual(p,t);if(denied)throw Error('denied');return structuredClone(marker);},async releaseUnknownVerified(p){calls.push('release');assert.deepEqual(p,t);assert.ok(Object.isFrozen(p)&&Object.isFrozen(p.scope));if(denied||conflict)throw Error('fence changed');if(durable===null){charge=0;writes++;durable={target:t,receipt};}if(lose)throw Error('lost response');return structuredClone(durable);}};
 const confirm=createWorkflowUnknownAbsenceConfirmation({async settledRemoval(){calls.push('read');return {target:t,writeState:'settled_unknown'};},async recordUnknownAbsent(p){calls.push('record');marker={state:'verified_absent_without_generation',target:p};return marker;},lookupUnknownAbsent:repo.lookupUnknownAbsent},{destinationId:t.destinationId,mode:t.mode,fingerprint:t.fingerprint,store:{destinationId:t.destinationId,async verifyNamespaceAbsent(){calls.push('verify');return {state:'verified_namespace_absent',objectId:t.objectId,transferAttemptId:t.transferAttemptId};}}});
 return {repo,confirm,calls,charge:()=>charge,writes:()=>writes,deny:()=>{denied=true;},conflict:()=>{conflict=true;},lose:()=>{lose=true;},setMarker:(v:unknown)=>{marker=v;},setDurable:(v:unknown)=>{durable=v;}};
}
test('unknown absence confirmation and separate release compose for both bindings',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const t={...target,mode},f=fixture(t);assert.deepEqual(await f.confirm.confirm(scope,t.reservationId,signal),{status:'verified_absent_without_generation',capacityReleased:false});assert.equal(f.charge(),100);assert.deepEqual(await create(f.repo).release(t,signal),receipt);assert.equal(f.charge(),0);assert.equal(f.writes(),1);assert.deepEqual(f.calls,['read','verify','read','record','lookup','marker','release']);assert.deepEqual(await create(f.repo).release(t,signal),receipt);assert.equal(f.writes(),1);}
});
test('missing, wrong-kind, stale or malformed markers cannot release',async()=>{
 for(const marker of [null,{state:'verified_absent',target},{state:'never_claimed',target},{state:'verified_absent_without_generation',target:{...target,generation:'g'}},{state:'verified_absent_without_generation',target:{...target,cleanupKey:u(99)}},{state:'verified_absent_without_generation',target:{...target,scope:{...scope,visitRevision:7}}},{state:'verified_absent_without_generation',target,capacityReleased:true}]){const f=fixture();f.setMarker(marker);await assert.rejects(create(f.repo).release(target,signal));assert.equal(f.charge(),100);assert.deepEqual(f.calls,['lookup','marker']);}
});
test('transaction revalidation conflict after marker read leaves charge unchanged',async()=>{
 const f=fixture();f.setMarker({state:'verified_absent_without_generation',target});const repo={...f.repo,async lookupUnknownAbsent(p:WorkflowCleanupUnknownTarget){const m=await f.repo.lookupUnknownAbsent(p);f.conflict();return m;}};const c=create(repo);await assert.rejects(c.release(target,signal));await assert.rejects(c.release(target,signal));assert.equal(f.charge(),100);assert.deepEqual(f.calls,['lookup','marker','release']);
});
test('lost release acknowledgement has authorized lookup-only recovery',async()=>{
 const f=fixture();f.setMarker({state:'verified_absent_without_generation',target});f.lose();const c=create(f.repo);assert.equal(await c.recover(target,signal),null);await assert.rejects(c.release(target,signal));assert.equal(f.charge(),0);assert.deepEqual(await c.recover(target,signal),receipt);f.deny();await assert.rejects(c.recover(target,signal));assert.deepEqual(f.calls,['lookup','lookup','marker','release','lookup','lookup']);assert.equal(f.writes(),1);
});
test('invalid target, revision exhaustion and mismatched receipts fail closed',async()=>{
 for(const bad of [{...target,generation:'g'},{...target,transferAttemptId:null},{...target,reservationId:'bad'},{...target,scope:{...scope,visitRevision:2147483647}},{...target,scope:{...scope,submissionRevision:2147483647}}]){const f=fixture();await assert.rejects(create(f.repo).release(bad as WorkflowCleanupUnknownTarget,signal));assert.deepEqual(f.calls,[]);}
 for(const raw of [{target:{...target,objectId:u(99)},receipt},{target,receipt:{...receipt,stepRevision:3}},{target,receipt:{...receipt,visitRevision:8}},{target,receipt:{...receipt,generation:null}},{target,receipt,extra:true}]){const f=fixture();f.setDurable(raw);await assert.rejects(create(f.repo).recover(target,signal));assert.deepEqual(f.calls,['lookup']);assert.equal(f.writes(),0);}
});
test('abort after marker prevents new release; exact concurrent replay releases once in fixture',async()=>{
 const f=fixture(),abort=new AbortController();f.setMarker({state:'verified_absent_without_generation',target});const repo={...f.repo,async lookupUnknownAbsent(p:WorkflowCleanupUnknownTarget){const m=await f.repo.lookupUnknownAbsent(p);abort.abort();return m;}};await assert.rejects(create(repo).release(target,abort.signal));assert.equal(f.charge(),100);assert.deepEqual(f.calls,['lookup','marker']);
 const g=fixture();g.setMarker({state:'verified_absent_without_generation',target});assert.deepEqual(await Promise.all([create(g.repo).release(target,signal),create(g.repo).release(target,signal)]),[receipt,receipt]);assert.equal(g.writes(),1);assert.equal(g.charge(),0);
});
