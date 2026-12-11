// Inactive strict cancellation and abandoned-reservation metadata contract.
import {storageId} from './user-storage-repository-scope.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {parseWorkflowAttachmentScope,type WorkflowAttachmentScope} from './workflow-attachment-contract.ts';
const fail=():never=>{throw Error('WORKFLOW_CANCELLATION_UNAVAILABLE');};
function exact(raw:unknown,keys:string):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export function parseWorkflowCancellationInput(raw:unknown){
 const v=exact(raw,'confirm,reservationId,scope');
 if(v.confirm!==true||!storageId(v.reservationId))return fail();
 return Object.freeze({scope:parseWorkflowAttachmentScope(v.scope),reservationId:v.reservationId,confirm:true as const});
}
export function parseWorkflowCancellationReceipt(raw:unknown,q:ReturnType<typeof parseWorkflowCancellationInput>){
 const v=exact(raw,'fieldId,reservationId,state,stepRevision,submissionId,submissionRevision,visitRevision'),s=q.scope;
 const unchanged=v.visitRevision===s.visitRevision&&v.submissionRevision===s.submissionRevision;
 const increment=v.visitRevision===s.visitRevision+1&&v.submissionRevision===s.submissionRevision+1&&s.visitRevision<2147483646&&s.submissionRevision<2147483646;
 if(v.reservationId!==q.reservationId||v.submissionId!==s.submissionId||v.fieldId!==s.fieldId||v.stepRevision!==s.stepRevision||(!unchanged&&!increment)||v.state!=='cancelled')return fail();
 return Object.freeze({...v});
}
export function parseWorkflowReservationPage(raw:unknown,s:WorkflowAttachmentScope,after:string|null,limit:number){
 if(!(after===null||storageId(after))||!Number.isSafeInteger(limit)||limit<1||limit>50)return fail();
 const v=exact(raw,'fieldId,items,nextAfter,submissionId,submissionRevision');
 if(v.submissionId!==s.submissionId||v.fieldId!==s.fieldId||v.submissionRevision!==s.submissionRevision||!Array.isArray(v.items)||v.items.length>limit)return fail();
 let last=after;
 const items=Object.freeze(v.items.map(row=>{
  const x=exact(row,'bytes,canCancel,fieldId,mime,reservationId,state');
  if(!storageId(x.reservationId)||last!==null&&x.reservationId<=last||x.fieldId!==s.fieldId||typeof x.bytes!=='number'||!Number.isSafeInteger(x.bytes)||x.bytes<1||x.bytes>10485760||
   !isAttachmentMime(x.mime)||typeof x.state!=='string'||!['reserved','expired','unconfirmed','committed','cancelled','removed','detached'].includes(x.state)||x.canCancel!==['reserved','expired'].includes(x.state))return fail();
  last=x.reservationId;return Object.freeze({...x});
 }));
 if(v.nextAfter!==null&&(!storageId(v.nextAfter)||v.nextAfter!==last||items.length!==limit))return fail();
 return Object.freeze({submissionId:s.submissionId,fieldId:s.fieldId,submissionRevision:s.submissionRevision,items,nextAfter:v.nextAfter});
}
