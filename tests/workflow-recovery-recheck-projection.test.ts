import {test} from 'node:test';
import assert from 'node:assert/strict';
import {parseRecoveryPageInput,parseRecoveryJobsPage,parseAssignedRecoveryJobsPage} from '../src/storage/workflow-attachment-recovery-continuation.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const q=parseRecoveryPageInput({organizationId:id(1),after:null,limit:10});
const row={attemptId:id(2),operationId:id(3),groupId:id(4),submissionId:id(5),fieldId:id(6),jobId:id(7),bytes:1024,action:'put',status:'inspection-unconfirmed-held',canRenew:false,canApproveRecheck:false,canExecuteRecheck:false};
const page=(changes:Record<string,unknown>={})=>({organizationId:q.organizationId,items:[{...row,...changes}],nextAfter:null});
test('owner recheck approval affordance is accepted only on unconfirmed initial inspection',()=>{
 assert.equal(parseRecoveryJobsPage(page({canApproveRecheck:true}),q).items[0].canApproveRecheck,true);
 assert.throws(()=>parseRecoveryJobsPage(page({status:'recheck-approved-held',canApproveRecheck:true}),q));
 assert.throws(()=>parseAssignedRecoveryJobsPage(page({canApproveRecheck:true}),q));
});
test('assigned recheck execution requires the approved recheck state',()=>{
 assert.equal(parseAssignedRecoveryJobsPage(page({status:'recheck-approved-held',canExecuteRecheck:true}),q).items[0].canExecuteRecheck,true);
 for(const status of ['inspection-unconfirmed-held','recheck-expired-held','recheck-unconfirmed-held','observed-held','approved-held'])assert.throws(()=>parseAssignedRecoveryJobsPage(page({status,canExecuteRecheck:true}),q));
});
test('wrong-session or unavailable recheck can be displayed without execution permission',()=>{
 const result=parseAssignedRecoveryJobsPage(page({status:'recheck-approved-held'}),q);
 assert.equal(result.items[0].canExecuteRecheck,false);
});
test('legacy, conflicting and overexposed response records fail closed',()=>{
 const legacy={...row} as Partial<typeof row>;delete legacy.canApproveRecheck;delete legacy.canExecuteRecheck;
 assert.throws(()=>parseRecoveryJobsPage({...page(),items:[legacy]},q));
 assert.throws(()=>parseRecoveryJobsPage(page({canApproveRecheck:true,canExecuteRecheck:true}),q));
 assert.throws(()=>parseAssignedRecoveryJobsPage(page({operatorSession:id(8)}),q));
 assert.throws(()=>parseAssignedRecoveryJobsPage(page({status:'awaiting-approval-held',jobId:null}),q));
 assert.throws(()=>parseAssignedRecoveryJobsPage(page({status:'inspection-expired-held',canRenew:true}),q));
});
