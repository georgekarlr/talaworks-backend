import {parseWorkflowAttachmentScope,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import {parseUnifiedForm,validateUnifiedSubmission,type VerifiedAttachment} from './unified-form.ts';
import {previewConditionalForm} from './workflow-conditions.ts';
import type {WorkflowSubmissionAttachmentEvidence} from './workflow-submission-attachment-evidence.ts';
import type {AttachmentDraftContext} from './workflow-attachment-preflight.ts';
const fail=():never=>{throw Error('WORKFLOW_SUBMISSION_ATTACHMENT_HISTORY_INVALID');};
function record(v:unknown,keys:string):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();
 return v as Record<string,unknown>;
}
// All inputs are private historical data from a fresh authorized repository
// read, not live draft state or applicant-supplied proof. Expected scope is
// the exact accepted PRE-submit scope, not today's visit revision.
// Validation cannot establish repository completeness, durable acceptance,
// current file availability or permission to download.
export function parseHistoricalWorkflowAttachmentEvidence(expected:WorkflowAttachmentScope,raw:unknown,accepted:Pick<AttachmentDraftContext,'form'|'answers'|'conditional'>):WorkflowSubmissionAttachmentEvidence{
 const scope=parseWorkflowAttachmentScope(expected),p=record(raw,'attachments,scope'),actual=parseWorkflowAttachmentScope(p.scope);
 if(JSON.stringify(scope)!==JSON.stringify(actual)||!Array.isArray(p.attachments))return fail();
 const form=parseUnifiedForm(accepted.form),attachments=p.attachments as VerifiedAttachment[];
 let visibleForm=form,answers=accepted.answers;
 if(accepted.conditional!==null){
  const preview=previewConditionalForm(form,accepted.conditional.config,accepted.conditional.routeIds,answers);
  if(preview.hiddenFieldIds.some(id=>Object.hasOwn(answers as object,id)))return fail();
  const visible=new Set(preview.visibleFieldIds);
  visibleForm={...form,fields:form.fields.filter(f=>visible.has(f.id))};answers=preview.answers;
 }
 // Reuse full field, answer, MIME, size, count and uniqueness validation.
 // Historical rows must already be canonical: do not repair or sort them.
 validateUnifiedSubmission(visibleForm,answers,attachments,true);
 const copied:Readonly<VerifiedAttachment>[]=[];
 for(const a of attachments){
  if(copied.length&&copied[copied.length-1].attachmentId>=a.attachmentId)return fail();
  copied.push(Object.freeze({attachmentId:a.attachmentId,fieldId:a.fieldId,bytes:a.bytes,mime:a.mime}));
 }
 return Object.freeze({scope:Object.freeze({...scope}),attachments:Object.freeze(copied)});
}
