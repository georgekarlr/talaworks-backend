import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkflowAttachmentRelease as create,type WorkflowReleaseRepository} from '../src/workflow/workflow-attachment-release.ts';
import type {WorkflowAbsenceTarget} from '../src/workflow/workflow-attachment-absence.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:1,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:6,stepRevision:2,submissionRevision:5};
const target={scope,reservationId:u(9),fieldId:u(10),cleanupKey:u(11),transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed' as const,fingerprint:'a'.repeat(64),objectId:u(14),generation:'gen-1',state:'removal_pending' as const};
const receipt={reservationId:target.reservationId,submissionId:scope.submissionId,fieldId:target.fieldId,visitRevision:7,stepRevision:2,submissionRevision:6,state:'released'};
const signal=new AbortController().signal;
function fixture(){
 const calls:string[]=[];let durable:unknown=null,marker:unknown={state:'verified_absent',target},charge=100,lose=false,authorized=true,mutable=true;
 const repo:WorkflowReleaseRepository={async lookupReleased(t){calls.push('lookup');assert.deepEqual(t,target);if(!authorized)throw Error('denied');return structuredClone(durable);},async lookupVerifiedAbsent(t){calls.push('marker');assert.deepEqual(t,target);return structuredClone(marker);},async releaseVerified(t){calls.push('release');assert.deepEqual(t,target);assert.ok(Object.isFrozen(t)&&Object.isFrozen(t.scope));if(!mutable||!authorized)throw Error('conflict');if(durable===null){charge=0;durable={target,receipt};}if(lose)throw Error('lost response');return structuredClone(durable);}};
 return {repo,calls,charge:()=>charge,setMarker:(v:unknown)=>{marker=v;},setDurable:(v:unknown)=>{durable=v;},lose:()=>{lose=true;},deny:()=>{authorized=false;},freeze:()=>{mutable=false;}};
}
test('verified release requires fresh lookup and exact durable marker, returns minimal receipt',async()=>{
 const f=fixture();const c=create(f.repo);assert.deepEqual(await c.release(target,signal),receipt);assert.equal(f.charge(),0);assert.deepEqual(f.calls,['lookup','marker','release']);
 assert.deepEqual(await create(f.repo).release(target,signal),receipt);assert.deepEqual(f.calls,['lookup','marker','release','lookup']);
});
test('missing, mismatched, or extra marker evidence never releases',async()=>{
 for(const marker of [null,{state:'verified_absent',target:{...target,generation:'wrong'}},{state:'verified_absent',target:{...target,scope:{...scope,visitRevision:7}}},{state:'unknown',target},{state:'verified_absent',target,extra:true}]){
  const f=fixture();f.setMarker(marker);await assert.rejects(create(f.repo).release(target,signal));assert.equal(f.charge(),100);assert.deepEqual(f.calls,['lookup','marker']);
 }
});
test('lost release acknowledgement recovers by lookup only, no repeated release',async()=>{
 const f=fixture();f.lose();const c=create(f.repo);await assert.rejects(c.release(target,signal));assert.equal(f.charge(),0);await assert.rejects(c.release(target,signal));assert.deepEqual(await c.recover(target,signal),receipt);assert.deepEqual(f.calls,['lookup','marker','release','lookup']);
 f.deny();await assert.rejects(c.recover(target,signal));assert.equal(f.calls.at(-1),'lookup');
});
test('null recovery stays read-only and freeze conflict preserves charge',async()=>{
 const f=fixture();const c=create(f.repo);assert.equal(await c.recover(target,signal),null);f.freeze();await assert.rejects(c.release(target,signal));assert.equal(f.charge(),100);assert.deepEqual(f.calls,['lookup','lookup','marker','release']);
});
test('malformed receipt and invalid revision/target are rejected',async()=>{
 for(const bad of [{...receipt,visitRevision:8},{...receipt,stepRevision:3},{...receipt,state:'committed'},{...receipt,objectId:u(14)}]){
  const f=fixture();f.setDurable({target,receipt:bad});await assert.rejects(create(f.repo).recover(target,signal));assert.deepEqual(f.calls,['lookup']);
 }
 for(const bad of [{...target,scope:{...scope,visitRevision:2147483647}},{...target,scope:{...scope,submissionRevision:2147483647}},{...target,generation:''},{...target,reservationId:'bad'}]){
  const f=fixture();await assert.rejects(create(f.repo).release(bad,signal));assert.deepEqual(f.calls,[]);
 }
});
test('abort during marker lookup or before call prevents release',async()=>{
 const f=fixture(),abort=new AbortController();const repo={...f.repo,async lookupVerifiedAbsent(t:WorkflowAbsenceTarget){const v=await f.repo.lookupVerifiedAbsent(t);abort.abort();return v;}};
 await assert.rejects(create(repo).release(target,abort.signal));assert.equal(f.charge(),100);assert.deepEqual(f.calls,['lookup','marker']);
 await assert.rejects(create(repo).release(target,abort.signal));assert.deepEqual(f.calls,['lookup','marker']);
});
