// Metadata-only retirement. No provider action or original filename.
import {storageId} from './user-storage-repository-scope.ts';
import {parseWorkflowAttachmentScope} from './workflow-attachment-contract.ts';
const fail=():never=>{throw Error('WORKFLOW_RETIREMENT_UNAVAILABLE');};
function exact(raw:unknown,keys:string){if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();return raw as Record<string,unknown>;}
export function parseWorkflowDetach(raw:unknown){
 const q=exact(raw,'attachmentId,confirm,scope');
 if(!storageId(q.attachmentId)||q.confirm!==true)return fail();
 return Object.freeze({attachmentId:q.attachmentId,confirm:true,scope:parseWorkflowAttachmentScope(q.scope)});
}
export function parseWorkflowDetachReceipt(raw:unknown,q:ReturnType<typeof parseWorkflowDetach>){
 const v=exact(raw,'attachmentId,fieldId,state,stepRevision,submissionId,submissionRevision,visitRevision'),s=q.scope;
 if(v.attachmentId!==q.attachmentId||v.fieldId!==s.fieldId||v.submissionId!==s.submissionId||v.stepRevision!==s.stepRevision||v.state!=='detached-held'||
 !((v.visitRevision===s.visitRevision&&v.submissionRevision===s.submissionRevision)||(v.visitRevision===s.visitRevision+1&&v.submissionRevision===s.submissionRevision+1)))return fail();
 return Object.freeze({...v});
}
export function parseClosedRetirement(raw:unknown){
 const q=exact(raw,'confirm,organizationId,reservationId');
 if(!storageId(q.organizationId)||!storageId(q.reservationId)||q.confirm!==true)return fail();
 return Object.freeze({organizationId:q.organizationId,reservationId:q.reservationId,confirm:true});
}
export function parseClosedRetirementReceipt(raw:unknown,q:ReturnType<typeof parseClosedRetirement>){
 const v=exact(raw,'reservationId,state');if(v.reservationId!==q.reservationId||v.state!=='retired-unclaimed')return fail();
 return Object.freeze({reservationId:q.reservationId,state:'retired-unclaimed' as const});
}
