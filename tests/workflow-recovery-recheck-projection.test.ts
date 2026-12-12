import {test} from 'node:test';
import assert from 'node:assert/strict';
import {parseRecoveryPageInput,parseRecoveryJobsPage,parseAssignedRecoveryJobsPage} from '../src/storage/workflow-attachment-recovery-continuation.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const q=parseRecoveryPageInput({organizationId:id(1),after:null,limit:10});
const row={attemptId:id(2),operationId:id(3),groupId:id(4),submissionId:id(5),fieldId:id(6),jobId:id(7),bytes:1024,action:'put',status:'inspection-unconfirmed-held',canRenew:false,canApproveRecheck:false,canExecuteRecheck:false,canApproveRemoval:false,canExecuteRemoval:false,canSettleRemoval:false};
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

test('removal owner approval is restricted to positive observation and never belongs to assigned jobs',()=>{
 assert.equal(parseRecoveryJobsPage(page({status:'observed-held',canApproveRemoval:true}),q).items[0].canApproveRemoval,true);
 assert.throws(()=>parseAssignedRecoveryJobsPage(page({status:'observed-held',canApproveRemoval:true}),q));
 assert.throws(()=>parseRecoveryJobsPage(page({canApproveRemoval:true}),q));
});
test('operator removal and settlement require distinct canonical states',()=>{
 assert.equal(parseAssignedRecoveryJobsPage(page({status:'removal-approved-held',canExecuteRemoval:true}),q).items[0].canExecuteRemoval,true);
 assert.equal(parseAssignedRecoveryJobsPage(page({status:'removal-evidence-held',canSettleRemoval:true}),q).items[0].canSettleRemoval,true);
 for(const status of ['observed-held','removal-unconfirmed-held','removal-expired-held','removed']){
  assert.throws(()=>parseAssignedRecoveryJobsPage(page({status,canExecuteRemoval:true}),q));
  assert.throws(()=>parseAssignedRecoveryJobsPage(page({status,canSettleRemoval:true}),q));
 }
 assert.throws(()=>parseAssignedRecoveryJobsPage(page({status:'removal-evidence-held',canExecuteRemoval:true,canSettleRemoval:true}),q));
});
test('unavailable cleanup and wrong settlement session remain display only',()=>{
 assert.equal(parseAssignedRecoveryJobsPage(page({status:'removal-approved-held'}),q).items[0].canExecuteRemoval,false);
 assert.equal(parseAssignedRecoveryJobsPage(page({status:'removal-evidence-held'}),q).items[0].canSettleRemoval,false);
 assert.throws(()=>parseAssignedRecoveryJobsPage(page({status:'removal-expired-held',canRenew:true}),q));
});
test('missing new removal permissions and private evidence fail closed',()=>{
 const legacy={...row} as Partial<typeof row>;delete legacy.canApproveRemoval;delete legacy.canExecuteRemoval;delete legacy.canSettleRemoval;
 assert.throws(()=>parseRecoveryJobsPage({...page(),items:[legacy]},q));
 assert.throws(()=>parseAssignedRecoveryJobsPage(page({status:'removal-evidence-held',evidenceDigest:'a'.repeat(64)}),q));
});
