import {parseWorkflowAttachmentScope,hasWorkflowAttachmentRevisionHeadroom,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import {workflowAttachmentReadiness,type AttachmentDraftContext} from './workflow-attachment-preflight.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_REMOVAL_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const removable=['reserved','unconfirmed','expired','committed'] as const;
type RemovableState=typeof removable[number];
export type WorkflowRemovalIntent=Readonly<{scope:Readonly<WorkflowAttachmentScope>;reservationId:string;fieldId:string;requestKey:string;priorState:RemovableState}>;
// NEW intent only. Load a complete canonical draft snapshot under authorized
// locks; check exact request-key replay BEFORE this helper. Hidden fields are
// removable too. A request is not permission to delete or release a charge.
// Future transaction must recheck transfer claims, accepted evidence, freeze,
// current revisions and shared locks, persist intent, and fence further writes.
// Two increments are proposed for intent + release, not the entire lifecycle.
export function preflightWorkflowAttachmentRemoval(ctx:AttachmentDraftContext,raw:unknown):WorkflowRemovalIntent{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='requestKey,reservationId,stepRevision,submissionRevision,visitRevision')return fail();
 const p=raw as Record<string,unknown>,scope=parseWorkflowAttachmentScope(ctx.scope);
 if(!id(p.requestKey)||!id(p.reservationId)||p.visitRevision!==scope.visitRevision||p.stepRevision!==scope.stepRevision||p.submissionRevision!==scope.submissionRevision||!hasWorkflowAttachmentRevisionHeadroom(scope))return fail();
 // Reuse full snapshot validation, including hidden and released rows, before
 // inspecting the exact reservation. Readiness itself is NOT authorization.
 workflowAttachmentReadiness(ctx);
 const rows=(ctx.snapshot as {rows:Record<string,unknown>[]}).rows;
 const row=rows.find(r=>r.reservationId===p.reservationId);
 if(!row||!id(row.fieldId)||!removable.includes(row.state as RemovableState))return fail();
 return Object.freeze({scope:Object.freeze(scope),reservationId:p.reservationId,fieldId:row.fieldId,requestKey:p.requestKey,priorState:row.state as RemovableState});
}
