import {parseUnifiedForm} from './unified-form.ts';
import {hasWorkflowAttachmentRevisionHeadroom,parseWorkflowAttachmentScope,validateWorkflowAttachmentSubmission,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import {validateConditionalSubmission} from './workflow-conditions.ts';
import {isAttachmentMime} from '../storage/attachment-formats.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_PREFLIGHT_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
function record(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
// Internal applicant draft context. Load the complete snapshot and sealed
// template/conditions in the authorized transaction, not from client JSON.
// This helper does not authorize, reserve, commit, release, or calculate quota.
export type AttachmentDraftContext={scope:WorkflowAttachmentScope;state:'awaiting_submission'|'draft';form:unknown;answers:unknown;snapshot:unknown;conditional:null|{config:unknown;routeIds:readonly string[]}};
export function workflowAttachmentReadiness(ctx:AttachmentDraftContext){
 const scope=parseWorkflowAttachmentScope(ctx.scope),form=parseUnifiedForm(ctx.form);
 if(ctx.state!=='awaiting_submission'&&ctx.state!=='draft')return fail();
 // Validate every canonical row before filtering. Hidden files stay live.
 const full=validateWorkflowAttachmentSubmission(scope,form,ctx.answers,ctx.snapshot,false);
 const conditional=ctx.conditional===null?null:validateConditionalSubmission(scope,form,ctx.conditional.config,ctx.conditional.routeIds,ctx.answers,ctx.snapshot,false);
 const hidden=new Set(conditional?.hiddenFieldIds??[]),counts=new Map(full.fields.map(f=>[f.fieldId,f]));
 const fields=form.fields.flatMap(f=>{
  if(f.type!=='attachment')return [];
  const c=counts.get(f.id);if(!c)return fail();
  const activeCount=c.committed+c.pending,visible=!hidden.has(f.id);
  return [{fieldId:f.id,visible,minimum:f.minFiles,maximum:f.maxFiles,activeCount,committedCount:visible?c.committed:0,pendingCount:c.pending,cleanupRequired:!visible&&activeCount>0,requirementsMet:visible?c.committed>=f.minFiles:activeCount===0,canReserveNew:hasWorkflowAttachmentRevisionHeadroom(scope)&&visible&&(f.maxFiles===null||activeCount<f.maxFiles),transportMaxBytes:Math.min(MAX_STAGED_BYTES,f.maxBytes??MAX_STAGED_BYTES)}];
 });
 return {submissionId:scope.submissionId,visitRevision:scope.visitRevision,stepRevision:scope.stepRevision,submissionRevision:scope.submissionRevision,fields,pendingCount:full.pendingCount,attachmentRequirementsMet:full.pendingCount===0&&fields.every(f=>f.requirementsMet)};
}
// Only for a NEW reservation after the repository checks the exact request
// key under lock. Existing request replay must use stored identity/evidence;
// a full slot is not a reason to create a second reservation on retry.
// Destination selection, quota, freeze, authorization, replay and mutation
// remain canonical database responsibilities. No filename or provider input.
export function preflightNewWorkflowAttachment(ctx:AttachmentDraftContext,raw:unknown){
 const request=record(raw,'bytes,fieldId,mime,requestKey,sha256,stepRevision,submissionRevision,visitRevision');
 const scope=parseWorkflowAttachmentScope(ctx.scope);
 if(request.visitRevision!==scope.visitRevision||request.stepRevision!==scope.stepRevision||request.submissionRevision!==scope.submissionRevision||!id(request.fieldId)||!id(request.requestKey)||typeof request.bytes!=='number'||!Number.isSafeInteger(request.bytes)||request.bytes<1||request.bytes>MAX_STAGED_BYTES||!isAttachmentMime(request.mime)||typeof request.sha256!=='string'||!/^[0-9a-f]{64}$/.test(request.sha256))return fail();
 const readiness=workflowAttachmentReadiness(ctx),status=readiness.fields.find(f=>f.fieldId===request.fieldId),field=parseUnifiedForm(ctx.form).fields.find(f=>f.id===request.fieldId);
 if(!status?.canReserveNew||!field||field.type!=='attachment'||request.bytes>status.transportMaxBytes||!field.allowedMimeTypes.includes(request.mime))return fail();
 return {scope,fieldId:request.fieldId,requestKey:request.requestKey,bytes:request.bytes,mime:request.mime,sha256:request.sha256};
}
