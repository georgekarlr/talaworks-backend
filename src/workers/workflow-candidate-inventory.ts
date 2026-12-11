// Source-only inventory for frontend integration. This is not a router,
// availability response, public capability grant, or deployment entrypoint.
import {workflowAttachmentRoute} from './workflow-storage-route.ts';
import {workflowRecoveryRoute,type WorkflowRecoverySurface} from './workflow-recovery-route.ts';
export const WORKFLOW_METADATA_SURFACES=Object.freeze(['owner','applicant','staff','inspection','cleanup'] as const satisfies readonly WorkflowRecoverySurface[]);
export type WorkflowCandidateSurface='attachment'|WorkflowRecoverySurface;
export function describeWorkflowCandidate(path:string){
 const matches:{surface:WorkflowCandidateSurface;kind:string;method:string}[]=[];
 const attachment=workflowAttachmentRoute(path);
 if(attachment)matches.push({surface:'attachment',kind:attachment.kind,method:attachment.method});
 for(const surface of WORKFLOW_METADATA_SURFACES){
  const route=workflowRecoveryRoute(path,surface);
  if(route)matches.push({surface,kind:route.kind,method:route.method});
 }
 if(matches.length!==1)return undefined;
 return Object.freeze({...matches[0],available:false as const});
}
// Separate future D3 capability vocabulary: do not mutate the exact legacy
// capability envelope until backend and frontend can be reviewed together.
export const WORKFLOW_CANDIDATE_CAPABILITIES=Object.freeze({
 workflowOwnerConfiguration:false,
 workflowApplicantLifecycle:false,
 workflowStaffLifecycle:false,
 workflowConversation:false,
 workflowStaffAssignments:false,
 workflowAttachmentTransfer:false,
 workflowAttachmentMultipart:false,
 workflowAttachmentRead:false,
 workflowAttachmentRetirement:false,
 workflowAttachmentRecovery:false,
 workflowAttachmentCleanup:false,
} as const);
