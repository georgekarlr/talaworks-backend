import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkflowNeverClaimedRelease as create,type WorkflowNeverClaimedRepository,type WorkflowNeverClaimedTarget} from '../src/workflow/workflow-attachment-never-claimed.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:1,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:6,stepRevision:2,submissionRevision:5};
const target:WorkflowNeverClaimedTarget={scope,reservationId:u(9),fieldId:u(10),cleanupKey:u(11),destinationId:u(12),mode:'talaworks_managed',fingerprint:'a'.repeat(64),objectId:u(13),transferAttemptId:null,generation:null,claimHistory:'never_claimed',state:'removal_pending'};
const receipt={reservationId:target.reservationId,submissionId:scope.submissionId,fieldId:target.fieldId,visitRevision:7,stepRevision:2,submissionRevision:6,state:'released'};
const signal=new AbortController().signal;
function fixture(expected=target){
 const calls:string[]=[];let durable:unknown=null,charge=100,authorized=true,blocked=false,lose=false,writes=0;
 const repo:WorkflowNeverClaimedRepository={async lookupNeverClaimedRelease(t){calls.push('lookup');assert.deepEqual(t,expected);if(!authorized)throw Error('denied');return structuredClone(durable);},async releaseNeverClaimed(t){calls.push('release');assert.deepEqual(t,expected);assert.ok(Object.isFrozen(t)&&Object.isFrozen(t.scope));if(!authorized||blocked)throw Error('claim history or freeze');if(durable===null){durable={target:expected,receipt};charge=0;writes++;}if(lose)throw Error('lost acknowledgement');return structuredClone(durable);}};
 return {calls,repo,charge:()=>charge,writes:()=>writes,block:()=>{blocked=true;},deny:()=>{authorized=false;},lose:()=>{lose=true;},setDurable:(v:unknown)=>{durable=v;}};
}
test('never-claimed release is separate from provider absence and returns a minimal receipt',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const t={...target,mode},f=fixture(t);assert.deepEqual(await create(f.repo).release(t,signal),receipt);assert.equal(f.charge(),0);assert.equal(f.writes(),1);assert.deepEqual(f.calls,['lookup','release']);assert.deepEqual(await create(f.repo).release(t,signal),receipt);assert.equal(f.writes(),1);}
});
test('unknown generation, historical claim, extra evidence and invalid scope never reach repository',async()=>{
 for(const bad of [{...target,transferAttemptId:u(99)},{...target,generation:'gen-1'},{...target,claimHistory:'unknown'},{...target,claimHistory:'previously_claimed'},{...target,claimHistory:undefined},{...target,state:'reserved'},{...target,filename:'private'},{...target,reservationId:'bad'},{...target,scope:{...scope,visitRevision:2147483647}},{...target,scope:{...scope,submissionRevision:2147483647}}]){const f=fixture();await assert.rejects(create(f.repo).release(bad as WorkflowNeverClaimedTarget,signal));assert.deepEqual(f.calls,[]);assert.equal(f.charge(),100);}
});
test('transaction conflict after lookup preserves charge and does not retry',async()=>{
 const f=fixture();const repo={...f.repo,async lookupNeverClaimedRelease(t:WorkflowNeverClaimedTarget){const v=await f.repo.lookupNeverClaimedRelease(t);f.block();return v;}};const c=create(repo);await assert.rejects(c.release(target,signal));await assert.rejects(c.release(target,signal));assert.equal(f.charge(),100);assert.deepEqual(f.calls,['lookup','release']);
});
test('lost acknowledgement permits lookup-only recovery with fresh authorization',async()=>{
 const f=fixture();f.lose();const c=create(f.repo);await assert.rejects(c.release(target,signal));assert.equal(f.charge(),0);assert.deepEqual(await c.recover(target,signal),receipt);f.deny();await assert.rejects(c.recover(target,signal));assert.deepEqual(f.calls,['lookup','release','lookup','lookup']);assert.equal(f.writes(),1);
});
test('invalid receipt or changed historical target fails closed; missing receipt recovery is read-only',async()=>{
 const f=fixture();assert.equal(await create(f.repo).recover(target,signal),null);assert.deepEqual(f.calls,['lookup']);
 for(const value of [{target:{...target,objectId:u(99)},receipt},{target,receipt:{...receipt,visitRevision:8}},{target,receipt:{...receipt,stepRevision:3}},{target,receipt:{...receipt,generation:null}},{target,receipt,extra:true}]){f.setDurable(value);await assert.rejects(create(f.repo).recover(target,signal));}assert.equal(f.writes(),0);assert.equal(f.charge(),100);
});
test('aborted operation cannot release after lookup; concurrent exact replay charges once in fixture',async()=>{
 const f=fixture(),abort=new AbortController();const repo={...f.repo,async lookupNeverClaimedRelease(t:WorkflowNeverClaimedTarget){const v=await f.repo.lookupNeverClaimedRelease(t);abort.abort();return v;}};await assert.rejects(create(repo).release(target,abort.signal));assert.deepEqual(f.calls,['lookup']);assert.equal(f.charge(),100);
 const g=fixture();const results=await Promise.all([create(g.repo).release(target,signal),create(g.repo).release(target,signal)]);assert.deepEqual(results,[receipt,receipt]);assert.equal(g.writes(),1);assert.equal(g.charge(),0);
});
