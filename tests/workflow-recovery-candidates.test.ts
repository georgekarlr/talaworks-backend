import test from 'node:test';
import assert from 'node:assert/strict';
import {parseRecoveryCandidateInput,parseRecoveryCandidatePage} from '../src/storage/workflow-recovery-candidates-contract.ts';
import {workflowRecoveryRoute} from '../src/workers/workflow-recovery-route.ts';
import {workflowSignedPayload} from '../src/storage/workflow-attachment-signed-contract.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const actor=id(1),q=parseRecoveryCandidateInput({organizationId:id(2),attemptId:id(3),operationId:id(4),after:null,limit:1});
const page={organizationId:q.organizationId,attemptId:q.attemptId,operationId:q.operationId,groupId:id(5),items:[{principalId:id(6),role:'Manager'}],nextAfter:id(6)};
test('candidate route is inspection only and signs exact scope',()=>{
 const path='/api/v1/workflow-attachment-recovery/candidates/page';
 assert.equal(workflowRecoveryRoute(path,'inspection')?.kind,'recoveryCandidates');
 for(const surface of ['owner','cleanup','staff','applicant'] as const)assert.equal(workflowRecoveryRoute(path,surface),undefined);
 assert.deepEqual(workflowSignedPayload('recoveryCandidates',{p_request:q}),{p_request:q});
 assert.throws(()=>workflowSignedPayload('recoveryCandidates',{p_request:{...q,groupId:id(5)}}));
});
test('candidate page rejects self, wrong scope, non-manager, duplicate and invalid cursor',()=>{
 assert.deepEqual(parseRecoveryCandidatePage(page,q,actor),page);
 for(const p of [{...page,operationId:id(9)},{...page,items:[{principalId:actor,role:'Owner'}]},{...page,items:[{principalId:id(6),role:'Processor'}]},{...page,nextAfter:id(7)},{...page,items:[...page.items,...page.items]}])assert.throws(()=>parseRecoveryCandidatePage(p,q,actor));
});
