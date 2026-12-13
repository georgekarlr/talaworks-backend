import test from 'node:test';
import assert from 'node:assert/strict';
import {parseRecoveryJobsPage,parseRecoveryPageInput} from '../src/storage/workflow-attachment-recovery-continuation.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const q=parseRecoveryPageInput({organizationId:id(1),after:null,limit:10});
const row={attemptId:id(2),operationId:id(3),jobId:id(4),groupId:id(5),submissionId:id(6),fieldId:id(7),bytes:100,action:'put',status:'inspection-unconfirmed-held',canRenew:false,canApproveRecheck:true,canRecheck:false};
const page=(r:unknown)=>({organizationId:id(1),items:[r],nextAfter:null});
test('recheck page preserves explicit readiness and closed held states',()=>{
 for(const r of [row,{...row,status:'recheck-approved-held',canApproveRecheck:false,canRecheck:true},{...row,status:'recheck-expired-held',canApproveRecheck:false},{...row,status:'recheck-unconfirmed-held',canApproveRecheck:false}]){
  assert.deepEqual(parseRecoveryJobsPage(page(r),q).items[0],r);
 }
});
test('recheck page rejects missing, contradictory or inappropriate readiness',()=>{
 const {canRecheck,...missing}=row;
 for(const r of [missing,{...row,canRecheck:true},{...row,canApproveRecheck:'true'},{...row,status:'removed'},{...row,status:'recheck-expired-held',canApproveRecheck:false,canRecheck:true},{...row,jobId:null}])assert.throws(()=>parseRecoveryJobsPage(page(r),q));
});
