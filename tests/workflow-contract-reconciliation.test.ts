import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {describeWorkflowCandidate,WORKFLOW_CANDIDATE_CAPABILITIES} from '../src/workers/workflow-candidate-inventory.ts';
import {workflowRecoveryRoute, type WorkflowRecoverySurface} from '../src/workers/workflow-recovery-route.ts';
import {WORKFLOW_SIGNED_FIELDS} from '../src/storage/workflow-attachment-signed-contract.ts';
const id='12345678-1234-4234-8234-123456789abc';
const field='/api/v1/organizations/'+id+'/group-directory/'+id+'/workflow-applications/'+id+'/visits/'+id+'/steps/'+id+'/submissions/'+id+'/fields/'+id;
const routes=[
 ["applicant","applicantChatPage","/api/v1/workflow-applicant/chat/page","POST"],
 ["applicant","applicantChatSend","/api/v1/workflow-applicant/chat/send","POST"],
 ["applicant","applicantAdmission","/api/v1/workflow-applicant/admission","POST"],
 ["applicant","applicantStart","/api/v1/workflow-applicant/start","POST"],
 ["applicant","applicantSave","/api/v1/workflow-applicant/draft/save","POST"],
 ["applicant","applicantSubmit","/api/v1/workflow-applicant/submit","POST"],
 ["applicant","applicantJourneys","/api/v1/workflow-applicant/journeys/page","POST"],
 ["applicant","applicantVisits","/api/v1/workflow-applicant/visits/page","POST"],
 ["applicant","applicantSteps","/api/v1/workflow-applicant/steps/page","POST"],
 ["applicant","applicantUnits","/api/v1/workflow-applicant/units/page","POST"],
 ["applicant","applicantUnitDetail","/api/v1/workflow-applicant/units/detail","POST"],
 ["applicant","applicantGuide","/api/v1/workflow-applicant/guide","POST"],
 ["staff","staffChatPage","/api/v1/workflow-staff/chat/page","POST"],
 ["staff","staffChatSend","/api/v1/workflow-staff/chat/send","POST"],
 ["staff","staffVisits","/api/v1/workflow-staff/visits/page","POST"],
 ["staff","staffSteps","/api/v1/workflow-staff/steps/page","POST"],
 ["staff","staffUnits","/api/v1/workflow-staff/units/page","POST"],
 ["staff","staffUnitDetail","/api/v1/workflow-staff/units/detail","POST"],
 ["staff","staffTemplates","/api/v1/workflow-staff/templates/page","POST"],
 ["staff","staffRequestAdditional","/api/v1/workflow-staff/additional/request","POST"],
 ["staff","staffAccept","/api/v1/workflow-staff/units/accept","POST"],
 ["staff","staffRoutes","/api/v1/workflow-staff/routes","POST"],
 ["staff","staffTransition","/api/v1/workflow-staff/transition","POST"],
 ["owner","ownerAssignmentRoster","/api/v1/workflow-attachment-recovery/owner/assignments/roster","POST"],
 ["owner","ownerAssignmentDetail","/api/v1/workflow-attachment-recovery/owner/assignments/detail","POST"],
 ["owner","ownerAssignmentSet","/api/v1/workflow-attachment-recovery/owner/assignments/set","POST"],
 ["owner","ownerVersionDetail","/api/v1/workflow-attachment-recovery/owner/versions/detail","POST"],
 ["owner","ownerRouteTargets","/api/v1/workflow-attachment-recovery/owner/routes/targets","POST"],
 ["owner","ownerAllIncomingRoutes","/api/v1/workflow-attachment-recovery/owner/routes/incoming-page","POST"],
 ["owner","ownerVersions","/api/v1/workflow-attachment-recovery/owner/versions/page","POST"],
 ["owner","ownerDestinations","/api/v1/workflow-attachment-recovery/owner/destinations/page","POST"],
 ["owner","ownerIncomingRoutes","/api/v1/workflow-attachment-recovery/owner/routes/incoming","POST"],
 ["owner","ownerPublish","/api/v1/workflow-attachment-recovery/owner/publish","POST"],
 ["owner","ownerAcceptRoute","/api/v1/workflow-attachment-recovery/owner/routes/accept","POST"],
 ["owner","admissionReadiness","/api/v1/workflow-attachment-recovery/admission/readiness","POST"],
 ["owner","admissionConfigure","/api/v1/workflow-attachment-recovery/admission/configure","POST"],
 ["owner","recoveryOperators","/api/v1/workflow-attachment-recovery/owner/recovery-operators/page","POST"],
 ["owner","closedReservationPage","/api/v1/workflow-attachment-recovery/reservations/page","POST"],
 ["owner","retireUnspent","/api/v1/workflow-attachment-recovery/reservations/retire-unspent","POST"],
 ["owner","retireClosed","/api/v1/workflow-attachment-recovery/reservations/retire","POST"],
 ["inspection","recoveryCandidates","/api/v1/workflow-attachment-recovery/candidates/page","POST"],
 ["inspection","recoveryAssignedJobs","/api/v1/workflow-attachment-recovery/operator/jobs/page","POST"],
 ["inspection","recoveryJobs","/api/v1/workflow-attachment-recovery/jobs/page","POST"],
 ["inspection","recoveryApprove","/api/v1/workflow-attachment-recovery/approve","POST"],
 ["inspection","recoveryRecheckApprove","/api/v1/workflow-attachment-recovery/jobs/:id/recheck-approve","POST"],
 ["inspection","recoveryRecheck","/api/v1/workflow-attachment-recovery/jobs/:id/recheck","POST"],
 ["cleanup","removalSettle","/api/v1/workflow-attachment-recovery/jobs/:id/settle","POST"],
 ["inspection","recoveryRenew","/api/v1/workflow-attachment-recovery/jobs/:id/renew","POST"],
 ["cleanup","removalRenew","/api/v1/workflow-attachment-recovery/jobs/:id/removal-renew","POST"],
 ["inspection","recoveryInspect","/api/v1/workflow-attachment-recovery/jobs/:id/inspect","POST"],
 ["cleanup","removalApprove","/api/v1/workflow-attachment-recovery/jobs/:id/removal-approve","POST"],
 ["cleanup","removalExecute","/api/v1/workflow-attachment-recovery/jobs/:id/remove","POST"],
 ["attachment","reserve",":field/attachment-reservations","POST"],
 ["attachment","cancel",":field/attachment-reservations/:id/cancel","POST"],
 ["attachment","reservationPage",":field/reservation-pages","GET"],
 ["attachment","receipt",":field/attachment-reservations/:id/receipt","GET"],
 ["attachment","detach",":field/attachments/:id/detach","POST"],
 ["attachment","page",":field/attachments","GET"],
 ["attachment","download",":field/attachments/:id/download","GET"],
 ["attachment","multipartBegin",":field/attachment-reservations/:id/multipart","POST"],
 ["attachment","multipartStatus",":field/attachment-reservations/:id/multipart/:id","GET"],
 ["attachment","multipartPart",":field/attachment-reservations/:id/multipart/:id/parts/1","POST"],
 ["attachment","multipartFinish",":field/attachment-reservations/:id/multipart/:id/finish","POST"],
 ["attachment","multipartCommit",":field/attachment-reservations/:id/multipart/:id/commit","POST"],
 ["attachment","transfer",":field/attachment-reservations/:id/transfer","POST"],
] as const;
const surfaces=['owner','applicant','staff','inspection','cleanup'] as const satisfies readonly WorkflowRecoverySurface[];
test('all 64 route kinds are uniquely classified and unavailable',()=>{
 const paths=new Set<string>();
 for(const [surface,kind,template,method] of routes){
  const path=template.replace(':field',field).replaceAll(':id',id);
  assert.ok(!paths.has(path),path);paths.add(path);
  assert.deepEqual(describeWorkflowCandidate(path),{surface,kind,method,available:false},path);
  for(const other of surfaces)if(other!==surface)assert.equal(workflowRecoveryRoute(path,other),undefined,path);
  assert.equal(describeWorkflowCandidate(path+'/unknown'),undefined);
 }
 assert.equal(paths.size,65);
 assert.equal(Object.keys(WORKFLOW_CANDIDATE_CAPABILITIES).length,11);
 assert.ok(Object.values(WORKFLOW_CANDIDATE_CAPABILITIES).every(v=>v===false));
});
test('signed operation fields match the latest signed SQL inventory',()=>{
 const sql=readFileSync(new URL('../docs/sql/hosted-d3-workflow-recovery-assigned-inspection-candidate.sql',import.meta.url),'utf8');
 const allowlist=sql.match(/p_expected_operation=ANY\(ARRAY\[([\s\S]*?)\]\)/)?.[1];
 assert.ok(allowlist);
 const allowed=[...allowlist.matchAll(/'workflow\.(\w+)'/g)].map(x=>x[1]).sort();
 const dispatched=[...sql.matchAll(/WHEN 'workflow\.(\w+)' THEN result:=/g)].map(x=>x[1]).sort();
 const fields=Object.fromEntries([...sql.matchAll(/WHEN 'workflow\.(\w+)' THEN '([^']+)'/g)].map(x=>[x[1],x[2]]));
 const signed=Object.keys(WORKFLOW_SIGNED_FIELDS).sort();
 assert.equal(signed.length,78);
 assert.deepEqual(allowed,signed);assert.deepEqual(dispatched,signed);
 assert.deepEqual(Object.keys(fields).sort(),signed);
 for(const [operation,keys] of Object.entries(WORKFLOW_SIGNED_FIELDS))assert.equal(fields[operation],keys.join(','),operation);
});
