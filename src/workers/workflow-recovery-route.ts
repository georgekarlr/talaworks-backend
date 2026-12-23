// Separate unmounted operator surfaces. No overlap with ordinary storage.
import {OWNER_PUBLICATION_BYTES,OWNER_PUBLICATION_RPC_BYTES,OWNER_DETAIL_BYTES,workflowEnvelopeLimit} from '../storage/workflow-owner-limits.ts';
import {APPLICANT_WRITE_BYTES,APPLICANT_DETAIL_BYTES,applicantWrite,isApplicantLargeDetail,type ApplicantOperation} from '../storage/workflow-applicant-contract.ts';
import {STAFF_WRITE_BYTES,STAFF_DETAIL_BYTES,staffWrite,isStaffLargeDetail,type StaffOperation} from '../storage/workflow-staff-contract.ts';
import {type ConversationOperation,type AssignmentOperation,conversationWrite,assignmentWrite,CONVERSATION_WRITE_BYTES,ASSIGNMENT_WRITE_BYTES} from '../storage/workflow-conversation-assignment-contract.ts';
import {ApiError} from '../http/gateway.ts';
import {WORKFLOW_PRIVATE_RPC} from '../storage/workflow-attachment-private-transport.ts';
import type {StorageOutboundLane} from './user-storage-outbound-policy.ts';
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const bad=():never=>{throw new ApiError(400,'INVALID_REQUEST');};
export type WorkflowRecoverySurface='inspection'|'cleanup'|'applicant'|'staff'|'owner';
export type WorkflowRecoveryRouteKind=ConversationOperation|AssignmentOperation|StaffOperation|ApplicantOperation|'recoveryApprove'|'recoveryInspect'|'removalApprove'|'removalExecute'|'recoveryOperators'|'recoveryAssignedJobs'|'recoveryCandidates'|'recoveryJobs'|'recoveryRenew'|'removalRenew'|'recoveryRecheckApprove'|'recoveryRecheck'|'removalSettle'|'retireClosed'|'closedReservationPage'|'retireUnspent'|'admissionReadiness'|'admissionConfigure'|'ownerVersions'|'ownerDestinations'|'ownerIncomingRoutes'|'ownerPublish'|'ownerAcceptRoute'|'ownerVersionDetail'|'ownerRouteTargets'|'ownerAllIncomingRoutes';
const prefix='/api/v1/workflow-attachment-recovery';
const uuid='([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})';
const patterns=[
 ['inspection','recoveryRecheckApprove',new RegExp('^'+prefix+'/jobs/'+uuid+'/recheck-approve$')],
 ['inspection','recoveryRecheck',new RegExp('^'+prefix+'/jobs/'+uuid+'/recheck$')],
 ['cleanup','removalSettle',new RegExp('^'+prefix+'/jobs/'+uuid+'/settle$')],
 ['inspection','recoveryRenew',new RegExp('^'+prefix+'/jobs/'+uuid+'/renew$')],
 ['cleanup','removalRenew',new RegExp('^'+prefix+'/jobs/'+uuid+'/removal-renew$')],
 ['inspection','recoveryInspect',new RegExp('^'+prefix+'/jobs/'+uuid+'/inspect$')],
 ['cleanup','removalApprove',new RegExp('^'+prefix+'/jobs/'+uuid+'/removal-approve$')],
 ['cleanup','removalExecute',new RegExp('^'+prefix+'/jobs/'+uuid+'/remove$')]
] as const;
const applicantPaths:Readonly<Record<string,ApplicantOperation|ConversationOperation>>=Object.freeze({
 '/api/v1/workflow-applicant/chat/page':'applicantChatPage',
 '/api/v1/workflow-applicant/chat/send':'applicantChatSend',
 '/api/v1/workflow-applicant/admission':'applicantAdmission',
 '/api/v1/workflow-applicant/start':'applicantStart',
 '/api/v1/workflow-applicant/draft/save':'applicantSave',
 '/api/v1/workflow-applicant/submit':'applicantSubmit',
 '/api/v1/workflow-applicant/journeys/page':'applicantJourneys',
 '/api/v1/workflow-applicant/visits/page':'applicantVisits',
 '/api/v1/workflow-applicant/steps/page':'applicantSteps',
 '/api/v1/workflow-applicant/units/page':'applicantUnits',
 '/api/v1/workflow-applicant/units/detail':'applicantUnitDetail',
 '/api/v1/workflow-applicant/guide':'applicantGuide',
});
const staffPaths:Readonly<Record<string,StaffOperation|ConversationOperation>>=Object.freeze({
 '/api/v1/workflow-staff/chat/page':'staffChatPage',
 '/api/v1/workflow-staff/chat/send':'staffChatSend',
 '/api/v1/workflow-staff/visits/page':'staffVisits',
 '/api/v1/workflow-staff/steps/page':'staffSteps',
 '/api/v1/workflow-staff/units/page':'staffUnits',
 '/api/v1/workflow-staff/units/detail':'staffUnitDetail',
 '/api/v1/workflow-staff/templates/page':'staffTemplates',
 '/api/v1/workflow-staff/additional/request':'staffRequestAdditional',
 '/api/v1/workflow-staff/units/accept':'staffAccept',
 '/api/v1/workflow-staff/routes':'staffRoutes',
 '/api/v1/workflow-staff/transition':'staffTransition',
});
export function workflowRecoveryRoute(path:string,surface:WorkflowRecoverySurface){
 if(surface==='staff'){
  if(!Object.hasOwn(staffPaths,path))return undefined;
  return Object.freeze({kind:staffPaths[path],method:'POST' as const,jobId:null});
 }
 if(surface==='applicant'){
  if(!Object.hasOwn(applicantPaths,path))return undefined;
  return Object.freeze({kind:applicantPaths[path],method:'POST' as const,jobId:null});
 }
 if(surface==='owner'&&path===prefix+'/owner/assignments/roster')return Object.freeze({kind:'ownerAssignmentRoster' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/assignments/detail')return Object.freeze({kind:'ownerAssignmentDetail' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/assignments/set')return Object.freeze({kind:'ownerAssignmentSet' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/versions/detail')return Object.freeze({kind:'ownerVersionDetail' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/routes/targets')return Object.freeze({kind:'ownerRouteTargets' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/routes/incoming-page')return Object.freeze({kind:'ownerAllIncomingRoutes' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/versions/page')return Object.freeze({kind:'ownerVersions' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/destinations/page')return Object.freeze({kind:'ownerDestinations' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/routes/incoming')return Object.freeze({kind:'ownerIncomingRoutes' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/publish')return Object.freeze({kind:'ownerPublish' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/routes/accept')return Object.freeze({kind:'ownerAcceptRoute' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/admission/readiness')return Object.freeze({kind:'admissionReadiness' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/admission/configure')return Object.freeze({kind:'admissionConfigure' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/owner/recovery-operators/page')return Object.freeze({kind:'recoveryOperators' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/reservations/page')return Object.freeze({kind:'closedReservationPage' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/reservations/retire-unspent')return Object.freeze({kind:'retireUnspent' as const,method:'POST' as const,jobId:null});
 if(surface==='owner'&&path===prefix+'/reservations/retire')return Object.freeze({kind:'retireClosed' as const,method:'POST' as const,jobId:null});
 if(surface==='inspection'&&path===prefix+'/candidates/page')return Object.freeze({kind:'recoveryCandidates' as const,method:'POST' as const,jobId:null});
 if(surface==='inspection'&&path===prefix+'/operator/jobs/page')return Object.freeze({kind:'recoveryAssignedJobs' as const,method:'POST' as const,jobId:null});
 if(surface==='inspection'&&path===prefix+'/jobs/page')return Object.freeze({kind:'recoveryJobs' as const,method:'POST' as const,jobId:null});
 if(surface==='inspection'&&path===prefix+'/approve')return Object.freeze({kind:'recoveryApprove' as const,method:'POST' as const,jobId:null});
 for(const [allowed,kind,p] of patterns){
  if(allowed!==surface)continue;
  const m=p.exec(path);if(m)return Object.freeze({kind,method:'POST' as const,jobId:m[1]});
 }
 return undefined;
}
export const WORKFLOW_RECOVERY_HEADERS=Object.freeze(['authorization','content-type','x-talaworks-contract']);
export function planWorkflowRecoveryRequest(request:Request,surface:WorkflowRecoverySurface){
 const u=new URL(request.url),h=request.headers,route=workflowRecoveryRoute(u.pathname,surface);
 if(!route||request.method!==route.method||u.search||h.has('expect')||h.has('content-encoding')||h.has('transfer-encoding'))return bad();
 // Commands have operation-specific confirmation and scope validation.
 // Provider coordinates, credentials, and raw evidence are never accepted.
 if(h.get('content-type')!=='application/json')throw new ApiError(415,'JSON_REQUIRED');
 const raw=h.get('content-length');
 if(raw!==null&&!/^[1-9][0-9]{0,9}$/.test(raw)||!request.body)return bad();
 const length=raw===null?null:Number(raw);
 const max=route.kind==='ownerPublish'?OWNER_PUBLICATION_BYTES:applicantWrite(route.kind)?APPLICANT_WRITE_BYTES:staffWrite(route.kind)?STAFF_WRITE_BYTES:conversationWrite(route.kind)?CONVERSATION_WRITE_BYTES:assignmentWrite(route.kind)?ASSIGNMENT_WRITE_BYTES:1024;
 if(length!==null&&length>max)throw new ApiError(413,'REQUEST_TOO_LARGE');
 const headers=new Headers();
 for(const key of [...WORKFLOW_RECOVERY_HEADERS,'origin']){const v=h.get(key);if(v!==null)headers.set(key,v);}
 return {route,body:{kind:'json' as const,length,max:length??max,headers}};
}
const operations:Record<WorkflowRecoveryRouteKind,readonly string[]>={
 applicantChatPage:['workflow.applicantChatPage'],
 applicantChatSend:['workflow.applicantChatSend'],
 staffChatPage:['workflow.staffChatPage'],
 staffChatSend:['workflow.staffChatSend'],
 ownerAssignmentRoster:['workflow.ownerAssignmentRoster'],
 ownerAssignmentDetail:['workflow.ownerAssignmentDetail'],
 ownerAssignmentSet:['workflow.ownerAssignmentSet'],
 staffVisits:['workflow.staffVisits'],
 staffSteps:['workflow.staffSteps'],
 staffUnits:['workflow.staffUnits'],
 staffUnitDetail:['workflow.staffUnitDetail'],
 staffTemplates:['workflow.staffTemplates'],
 staffRequestAdditional:['workflow.staffRequestAdditional'],
 staffAccept:['workflow.staffAccept'],
 staffRoutes:['workflow.staffRoutes'],
 staffTransition:['workflow.staffTransition'],
 applicantAdmission:['workflow.applicantAdmission'],
 applicantStart:['workflow.applicantStart'],
 applicantSave:['workflow.applicantSave'],
 applicantSubmit:['workflow.applicantSubmit'],
 applicantJourneys:['workflow.applicantJourneys'],
 applicantVisits:['workflow.applicantVisits'],
 applicantSteps:['workflow.applicantSteps'],
 applicantUnits:['workflow.applicantUnits'],
 applicantUnitDetail:['workflow.applicantUnitDetail'],
 applicantGuide:['workflow.applicantGuide'],
 ownerVersionDetail:['workflow.ownerVersionDetail'],
 ownerRouteTargets:['workflow.ownerRouteTargets'],
 ownerAllIncomingRoutes:['workflow.ownerAllIncomingRoutes'],
 ownerVersions:['workflow.ownerVersions'],
 ownerDestinations:['workflow.ownerDestinations'],
 ownerIncomingRoutes:['workflow.ownerIncomingRoutes'],
 ownerPublish:['workflow.ownerPublish'],
 ownerAcceptRoute:['workflow.ownerAcceptRoute'],
 admissionReadiness:['workflow.admissionReadiness'],admissionConfigure:['workflow.admissionConfigure'],
 retireClosed:['workflow.retireClosed'],closedReservationPage:['workflow.closedReservationPage'],retireUnspent:['workflow.retireUnspent'],
 recoveryRecheckApprove:['workflow.recoveryRecheckApprove'],recoveryRecheck:['workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve'],removalSettle:['workflow.removalSettle'],
 recoveryCandidates:['workflow.recoveryCandidates'],
 recoveryOperators:['workflow.recoveryOperators'],
 recoveryAssignedJobs:['workflow.recoveryAssignedJobs'],
 recoveryJobs:['workflow.recoveryJobs'],recoveryRenew:['workflow.recoveryRenew'],removalRenew:['workflow.removalRenew'],
 recoveryApprove:['workflow.recoveryApprove'],recoveryInspect:['workflow.recoveryOpen','workflow.recoveryObserve'],
 removalApprove:['workflow.removalApprove'],removalExecute:['workflow.removalTarget','workflow.removalSpend','workflow.removalEvidence','workflow.removalTerminal']
};
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
// Frontend response limits are determined by the same route inventory.
export function workflowRecoveryOutboundLimit(project:string,kind:WorkflowRecoveryRouteKind,lane:StorageOutboundLane,input:unknown,init:RequestInit|undefined){
 if(typeof input!=='string'||!init||init.cache!=='no-store'||!['manual','error'].includes(init.redirect??''))return fail();
 const u=new URL(input),method=init.method??'GET',p=u.pathname.split('/');
 if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash||method==='GET'&&init.body!=null)return fail();
 if(lane==='user-storage'){
  if(u.origin!==project||u.pathname!=='/rest/v1/rpc/'+WORKFLOW_PRIVATE_RPC||u.search||method!=='POST'||typeof init.body!=='string'||new TextEncoder().encode(init.body).byteLength>(kind==='ownerPublish'?OWNER_PUBLICATION_RPC_BYTES:65536))return fail();
  const v=JSON.parse(init.body);
  if(!v||Object.keys(v).sort().join(',')!=='p_envelope,p_operation,p_signature'||!operations[kind].includes(v.p_operation)||
   typeof v.p_envelope!=='string'||new TextEncoder().encode(v.p_envelope).byteLength>workflowEnvelopeLimit(v.p_operation)||typeof v.p_signature!=='string'||!/^[a-f0-9]{64}$/.test(v.p_signature))return fail();
  return kind==='ownerVersionDetail'?OWNER_DETAIL_BYTES:isApplicantLargeDetail('workflow.'+kind)?APPLICANT_DETAIL_BYTES:isStaffLargeDetail('workflow.'+kind)?STAFF_DETAIL_BYTES:65536;
 }
 if(lane!=='provider'||(kind!=='recoveryInspect'&&kind!=='recoveryRecheck'&&kind!=='removalExecute'))return fail();
 if(method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search)return 65536;
 if((kind==='recoveryInspect'||kind==='recoveryRecheck')&&method==='GET'&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
  [...u.searchParams.keys()].join(',')==='fileId'&&opaque.test(u.searchParams.get('fileId')??''))return 10485760;
 if(method!=='POST'||!/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)||u.search||p.length!==4||p[1]!=='b2api'||p[2]!=='v4'||
  typeof init.body!=='string'||new TextEncoder().encode(init.body).byteLength>4096)return fail();
 const allowed=['b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files',
  ...((kind==='recoveryInspect'||kind==='recoveryRecheck')?['b2_list_parts','b2_get_file_info']:['b2_delete_file_version','b2_cancel_large_file'])];
 if(!allowed.includes(p[3]))return fail();
 // Object-specific argument checks and one mutation are enforced by
 // the private inner adapter. This is only the outer endpoint inventory.
 return 65536;
}
