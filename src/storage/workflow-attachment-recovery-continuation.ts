// Metadata-only discovery and bounded, explicit renewal commands.
import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_RECOVERY_CONTINUATION_UNAVAILABLE');};
export type ContinuationOperation='recoveryJobs'|'recoveryRenew'|'removalRenew';
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export function parseRecoveryPageInput(raw:unknown){
 const q=exact(raw,'after,limit,organizationId');
 if(!storageId(q.organizationId)||!(q.after===null||storageId(q.after))||typeof q.limit!=='number'||!Number.isSafeInteger(q.limit)||q.limit<1||q.limit>10)return fail();
 return Object.freeze({organizationId:q.organizationId,after:q.after,limit:q.limit});
}
export function parseRecoveryRenewInput(raw:unknown){
 const q=exact(raw,'confirm,jobId');
 if(q.confirm!==true||!storageId(q.jobId))return fail();
 return Object.freeze({jobId:q.jobId,confirm:true});
}
export function parseRecoveryContinuationCommand(op:ContinuationOperation,raw:unknown){
 return op==='recoveryJobs'?parseRecoveryPageInput(raw):parseRecoveryRenewInput(raw);
}
const states=['removed','removal-unconfirmed-held','removal-evidence-held','removal-expired-held','removal-approved-held','observed-held','inspection-unconfirmed-held','awaiting-approval-held','inspection-expired-held','approved-held','recheck-approved-held','recheck-expired-held','recheck-unconfirmed-held'];
export function parseRecoveryJobsPage(raw:unknown,q:ReturnType<typeof parseRecoveryPageInput>){
 const p=exact(raw,'items,nextAfter,organizationId');
 if(p.organizationId!==q.organizationId||!Array.isArray(p.items)||p.items.length>q.limit)return fail();
 let last=q.after;
 const items=Object.freeze(p.items.map(raw=>{
  const x=exact(raw,'action,attemptId,bytes,canApproveRecheck,canRecheck,canRenew,fieldId,groupId,jobId,operationId,status,submissionId');
  if(!storageId(x.attemptId)||last!==null&&x.attemptId<=last||!storageId(x.operationId)||!storageId(x.groupId)||!storageId(x.submissionId)||!storageId(x.fieldId)||
   !(x.jobId===null||storageId(x.jobId))||typeof x.bytes!=='number'||!Number.isSafeInteger(x.bytes)||x.bytes<1||x.bytes>10485760||
   typeof x.action!=='string'||!['put','start','part','finish'].includes(x.action)||typeof x.status!=='string'||!states.includes(x.status)||
   (x.jobId===null)!==(x.status==='awaiting-approval-held')||typeof x.canApproveRecheck!=='boolean'||typeof x.canRecheck!=='boolean'||
   x.canApproveRecheck&&x.status!=='inspection-unconfirmed-held'||x.canRecheck&&x.status!=='recheck-approved-held'||x.canApproveRecheck&&x.canRecheck||typeof x.canRenew!=='boolean'||x.canRenew&&!['inspection-expired-held','removal-expired-held'].includes(x.status))return fail();
  last=x.attemptId;return Object.freeze({...x});
 }));
 if(p.nextAfter!==null&&(!storageId(p.nextAfter)||p.nextAfter!==last||items.length!==q.limit))return fail();
 return Object.freeze({organizationId:q.organizationId,items,nextAfter:p.nextAfter});
}
export function parseRecoveryRenewReceipt(raw:unknown,jobId:string,phase:'inspection'|'removal'){
 const p=exact(raw,'expiresAt,jobId,phase,status');
 if(p.jobId!==jobId||p.phase!==phase||p.status!=='renewed-held'||typeof p.expiresAt!=='number'||!Number.isSafeInteger(p.expiresAt)||p.expiresAt<=Date.now()||p.expiresAt>Date.now()+600000)return fail();
 return Object.freeze({jobId,phase,status:'renewed-held' as const,expiresAt:p.expiresAt});
}
