import {parseUnifiedForm,validateUnifiedSubmission,type VerifiedAttachment} from './unified-form.ts';
import {isAttachmentMime} from '../storage/attachment-formats.ts';

// Private contract only. The future repository must load the sealed form,
// current authorized scope and ALL canonical reservation rows under lock.
// Never accept this snapshot, its ownership or its state from a browser.
export type WorkflowAttachmentOwner={organizationId:string;groupId:string;applicationId:string;applicantId:string;visitId:string;workflowVersion:number;stepInstanceId:string;templateId:string;submissionId:string};
export type WorkflowAttachmentScope=WorkflowAttachmentOwner&{visitRevision:number;stepRevision:number;submissionRevision:number};
const ownerKeys=['applicantId','applicationId','groupId','organizationId','stepInstanceId','submissionId','templateId','visitId','workflowVersion'] as const;
const revisionKeys=['stepRevision','submissionRevision','visitRevision'] as const;
const scopeKeys=[...ownerKeys,...revisionKeys].sort().join(',');
const states=['reserved','unconfirmed','expired','removal_pending','committed','released'] as const;
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_SCOPE_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const rev=(v:unknown):v is number=>typeof v==='number'&&Number.isInteger(v)&&v>=1&&v<=2147483647;
function obj(v:unknown,keys:string):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();
 return v as Record<string,unknown>;
}
function owner(v:Record<string,unknown>):WorkflowAttachmentOwner{
 for(const k of ownerKeys)if(k==='workflowVersion'?!rev(v[k]):!id(v[k]))return fail();
 return Object.fromEntries(ownerKeys.map(k=>[k,v[k]])) as WorkflowAttachmentOwner;
}
export function parseWorkflowAttachmentScope(raw:unknown):WorkflowAttachmentScope{
 const p=obj(raw,scopeKeys),o=owner(p);
 if(!rev(p.visitRevision)||!rev(p.stepRevision)||!rev(p.submissionRevision))return fail();
 return {...o,visitRevision:p.visitRevision,stepRevision:p.stepRevision,submissionRevision:p.submissionRevision};
}
// A new upload needs one visit/submission revision for reserve and one for
// commit. This does not change the historical receipt parsing contract.
export function hasWorkflowAttachmentRevisionHeadroom(scope:WorkflowAttachmentScope):boolean{
 return scope.visitRevision<=2147483645&&scope.submissionRevision<=2147483645;
}
// Pending and expired reservations remain live until the authoritative
// lifecycle releases them. A committed ID is projected only for a usable row.
// No storage coordinates, hashes, filenames or ownership data in the result.
export function validateWorkflowAttachmentSubmission(expected:WorkflowAttachmentScope,sealedForm:unknown,rawAnswers:unknown,rawSnapshot:unknown,complete:boolean){
 const scope=parseWorkflowAttachmentScope(expected),form=parseUnifiedForm(sealedForm),snapshot=obj(rawSnapshot,'rows,scope');
 const actual=parseWorkflowAttachmentScope(snapshot.scope);
 if(typeof complete!=='boolean'||[...ownerKeys,...revisionKeys].some(k=>scope[k]!==actual[k])||!Array.isArray(snapshot.rows))return fail();
 const fields=new Map(form.fields.filter(f=>f.type==='attachment').map(f=>[f.id,f]));
 const reservations=new Set<string>(),attachmentIds=new Set<string>(),committed:VerifiedAttachment[]=[];
 const counts=new Map([...fields.keys()].map(k=>[k,{fieldId:k,committed:0,pending:0}]));
 for(const raw of snapshot.rows){
  const row=obj(raw,'attachmentId,bytes,fieldId,mime,owner,reservationId,state'),o=owner(obj(row.owner,ownerKeys.join(',')));
  if(ownerKeys.some(k=>scope[k]!==o[k])||!id(row.reservationId)||reservations.has(row.reservationId)||!id(row.fieldId)||typeof row.bytes!=='number'||!Number.isSafeInteger(row.bytes)||row.bytes<1||!isAttachmentMime(row.mime)||!states.includes(row.state as typeof states[number]))return fail();
  reservations.add(row.reservationId);
  const field=fields.get(row.fieldId),count=counts.get(row.fieldId);
  if(!field||!count||!field.allowedMimeTypes.includes(row.mime)||field.maxBytes!==null&&row.bytes>field.maxBytes)return fail();
  if(row.state==='committed'){
   if(!id(row.attachmentId)||attachmentIds.has(row.attachmentId))return fail();
   attachmentIds.add(row.attachmentId);committed.push({attachmentId:row.attachmentId,fieldId:row.fieldId,bytes:row.bytes,mime:row.mime});count.committed++;
  }else{
   if(row.attachmentId!==null)return fail();
   if(row.state!=='released')count.pending++;
  }
  if(field.maxFiles!==null&&count.committed+count.pending>field.maxFiles)return fail();
 }
 const pendingCount=[...counts.values()].reduce((n,c)=>n+c.pending,0);
 // Even an optional field blocks submission while a live write/removal is
 // unresolved. Only canonical committed evidence counts toward required files.
 if(complete&&pendingCount!==0)return fail();
 const validated=validateUnifiedSubmission(form,rawAnswers,committed,complete);
 return {...validated,attachments:committed,fields:[...counts.values()],pendingCount};
}
