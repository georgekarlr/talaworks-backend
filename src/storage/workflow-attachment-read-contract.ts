// Inactive read-only workflow contracts. No provider metadata in page items.
import {storageId} from './user-storage-repository-scope.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {parseDownloadTarget} from './attachment-download.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_READ_UNAVAILABLE');};
const revision=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=1&&x<=2147483646;
const bytes=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=1&&x<=10485760;
function exact(raw:unknown,keys:string):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export type WorkflowAttachmentReadScope=Readonly<{
 organizationId:string;groupId:string;applicationId:string;visitId:string;stepInstanceId:string;
 submissionId:string;fieldId:string;submissionRevision:number;access:'applicant'|'staff';history:boolean;
}>;
export function parseWorkflowAttachmentReadScope(raw:unknown):WorkflowAttachmentReadScope{
 const v=exact(raw,'access,applicationId,fieldId,groupId,history,organizationId,stepInstanceId,submissionId,submissionRevision,visitId');
 if(!storageId(v.organizationId)||!storageId(v.groupId)||!storageId(v.applicationId)||!storageId(v.visitId)||!storageId(v.stepInstanceId)||
 !storageId(v.submissionId)||!storageId(v.fieldId)||!revision(v.submissionRevision)||(v.access!=='applicant'&&v.access!=='staff')||typeof v.history!=='boolean')return fail();
 return Object.freeze({organizationId:v.organizationId,groupId:v.groupId,applicationId:v.applicationId,visitId:v.visitId,stepInstanceId:v.stepInstanceId,
 submissionId:v.submissionId,fieldId:v.fieldId,submissionRevision:v.submissionRevision,access:v.access,history:v.history});
}
export function parseWorkflowAttachmentPage(raw:unknown,scope:WorkflowAttachmentReadScope,after:string|null,limit:number){
 if(!(after===null||storageId(after))||!Number.isSafeInteger(limit)||limit<1||limit>50)return fail();
 const v=exact(raw,'fieldId,items,nextAfter,submissionId,submissionRevision');
 if(v.submissionId!==scope.submissionId||v.fieldId!==scope.fieldId||v.submissionRevision!==scope.submissionRevision||!Array.isArray(v.items)||v.items.length>limit)return fail();
 let last=after;
 const items=Object.freeze(v.items.map(rawItem=>{
  const x=exact(rawItem,'attachmentId,bytes,fieldId,mime,state');
  if(!storageId(x.attachmentId)||last!==null&&x.attachmentId<=last||x.fieldId!==scope.fieldId||!bytes(x.bytes)||!isAttachmentMime(x.mime)||x.state!=='committed')return fail();
  last=x.attachmentId;
  return Object.freeze({attachmentId:x.attachmentId,fieldId:scope.fieldId,bytes:x.bytes,mime:x.mime,state:'committed' as const});
 }));
 if(v.nextAfter!==null&&(!storageId(v.nextAfter)||v.nextAfter!==last||items.length!==limit))return fail();
 return Object.freeze({submissionId:scope.submissionId,fieldId:scope.fieldId,submissionRevision:scope.submissionRevision,items,nextAfter:v.nextAfter});
}
export function parseWorkflowAttachmentDownloadTarget(raw:unknown,scope:WorkflowAttachmentReadScope,attachmentId:string,manifest:readonly RuntimeDestination[]){
 const v=exact(raw,'attachmentId,bytes,destinationId,fieldId,fingerprint,generation,mime,mode,objectId,sha256,submissionId,submissionRevision');
 if(!storageId(attachmentId)||v.fieldId!==scope.fieldId||v.submissionRevision!==scope.submissionRevision||!bytes(v.bytes)||
 !manifest.some(d=>d.destinationId===v.destinationId&&d.mode===v.mode&&d.fingerprint===v.fingerprint))return fail();
 const target=parseDownloadTarget(v,scope.submissionId,attachmentId);
 return Object.freeze({...target,fieldId:scope.fieldId,submissionRevision:scope.submissionRevision,mode:v.mode,fingerprint:v.fingerprint});
}
