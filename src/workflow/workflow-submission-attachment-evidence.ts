import {parseWorkflowAttachmentScope,validateWorkflowAttachmentSubmission,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import {validateConditionalSubmission} from './workflow-conditions.ts';
import type {AttachmentDraftContext} from './workflow-attachment-preflight.ts';
import type {VerifiedAttachment} from './unified-form.ts';
export type WorkflowSubmissionAttachmentEvidence=Readonly<{scope:Readonly<WorkflowAttachmentScope>;attachments:readonly Readonly<VerifiedAttachment>[]}>;
// Private candidate for the future submission transaction. Context must be
// loaded under canonical authorization and locks, with all reservation rows.
// This is the PRE-submit scope, not a submission receipt or download grant.
// The repository must atomically persist the exact accepted evidence with
// the submission; never reconstruct historical evidence from live rows.
export function prepareWorkflowSubmissionAttachmentEvidence(ctx:AttachmentDraftContext):WorkflowSubmissionAttachmentEvidence{
 if(ctx.state!=='awaiting_submission'&&ctx.state!=='draft')throw Error('WORKFLOW_SUBMISSION_ATTACHMENT_EVIDENCE_INVALID');
 const scope=parseWorkflowAttachmentScope(ctx.scope);
 const result=ctx.conditional===null
  ?validateWorkflowAttachmentSubmission(scope,ctx.form,ctx.answers,ctx.snapshot,true)
  :validateConditionalSubmission(scope,ctx.form,ctx.conditional.config,ctx.conditional.routeIds,ctx.answers,ctx.snapshot,true);
 // Canonical order independent of repository row ordering. Copy/freeze only
 // minimal attachment metadata, not answers or mutable storage coordinates.
 const attachments=result.attachments.map(a=>Object.freeze({...a})).sort((a,b)=>a.attachmentId<b.attachmentId?-1:a.attachmentId>b.attachmentId?1:0);
 return Object.freeze({scope:Object.freeze({...scope}),attachments:Object.freeze(attachments)});
}
