// Inactive separate signed D3 contract. No caller-selected path, ordinary
// D2 RPC allowlist change, credential acquisition, or live transport.
import {storageId} from './user-storage-repository-scope.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {parseWorkflowTransferRequest,parseWorkflowReservationInput,parseWorkflowAttachmentScope} from './workflow-attachment-contract.ts';
import {parseWorkflowAttachmentReadScope} from './workflow-attachment-read-contract.ts';
import {WORKFLOW_SINGLE_LIMIT} from './workflow-attachment-transaction-contract.ts';
import {parseWorkflowRemovalCommand} from './workflow-attachment-removal-command.ts';
import {parseRecoveryCandidateInput} from './workflow-recovery-candidates-contract.ts';
import {parseRecoveryContinuationCommand} from './workflow-attachment-recovery-continuation.ts';
import {parseRecoveryOperatorPageInput} from './workflow-recovery-operator-contract.ts';
import {parseWorkflowDetach,parseClosedRetirement,parseClosedReservationPageInput} from './workflow-attachment-retirement-contract.ts';
import {parseOwnerAdmissionCommand} from './workflow-owner-admission-contract.ts';
import {isOwnerOperation,parseOwnerCommand} from './workflow-owner-command-contract.ts';
import {workflowEnvelopeLimit} from './workflow-owner-limits.ts';
import {isApplicantOperation,parseApplicantCommand} from './workflow-applicant-contract.ts';
import {isStaffOperation,parseStaffCommand} from './workflow-staff-contract.ts';
import {isConversationOperation,isAssignmentOperation,parseConversationCommand,parseAssignmentCommand} from './workflow-conversation-assignment-contract.ts';
export const WORKFLOW_SIGNED_FIELDS={
 applicantChatPage:['p_request'],
 applicantChatSend:['p_request'],
 staffChatPage:['p_request'],
 staffChatSend:['p_request'],
 ownerAssignmentRoster:['p_request'],
 ownerAssignmentDetail:['p_request'],
 ownerAssignmentSet:['p_request'],
 staffVisits:['p_request'],
 staffSteps:['p_request'],
 staffUnits:['p_request'],
 staffUnitDetail:['p_request'],
 staffTemplates:['p_request'],
 staffRequestAdditional:['p_request'],
 staffAccept:['p_request'],
 staffRoutes:['p_request'],
 staffTransition:['p_request'],
 applicantAdmission:['p_request'],
 applicantStart:['p_request'],
 applicantSave:['p_request'],
 applicantSubmit:['p_request'],
 applicantJourneys:['p_request'],
 applicantVisits:['p_request'],
 applicantSteps:['p_request'],
 applicantUnits:['p_request'],
 applicantUnitDetail:['p_request'],
 applicantGuide:['p_request'],
 ownerVersionDetail:['p_request'],
 ownerRouteTargets:['p_request'],
 ownerAllIncomingRoutes:['p_request'],
 ownerVersions:['p_request'],
 ownerDestinations:['p_request'],
 ownerIncomingRoutes:['p_request'],
 ownerPublish:['p_request'],
 ownerAcceptRoute:['p_request'],
 admissionReadiness:['p_request'],
 admissionConfigure:['p_request'],
 closedReservationPage:['p_request'],
 retireUnspent:['p_request'],
 detach:['p_request'],
 retireClosed:['p_request'],
 recoveryRecheckApprove:['p_request'],
 recoveryRecheckOpen:['p_request'],
 recoveryRecheckObserve:['p_request'],
 removalEvidence:['p_request'],
 removalSettle:['p_request'],
 recoveryCandidates:['p_request'],
 recoveryOperators:['p_request'],
 recoveryAssignedJobs:['p_request'],
 recoveryJobs:['p_request'],
 recoveryRenew:['p_request'],
 removalRenew:['p_request'],
 removalApprove:['p_request'],
 removalTarget:['p_request'],
 removalSpend:['p_request'],
 removalTerminal:['p_request'],
 recoveryApprove:['p_request'],
 recoveryOpen:['p_request'],
 recoveryObserve:['p_request'],
 multipartDiscover:["p_destination","p_fingerprint","p_mode","p_request"],
 multipartClaim:["p_destination","p_fingerprint","p_mode","p_request"],
 multipartWork:["p_attempt","p_destination","p_fingerprint","p_mode","p_request"],
 multipartSpend:["p_attempt","p_destination","p_fingerprint","p_intent","p_mode","p_operation","p_part_sha1","p_part_sha256","p_request","p_sequence"],
 multipartObserve:["p_attempt","p_destination","p_fingerprint","p_intent","p_mode","p_operation","p_provider","p_request","p_result"],
 multipartStoredTarget:["p_attempt","p_destination","p_fingerprint","p_mode","p_request"],
 multipartPublish:["p_attempt","p_bytes","p_destination","p_fingerprint","p_generation","p_mime","p_mode","p_request","p_sha256"],
 cancel:['p_request'],
 reservationPage:['p_after','p_limit','p_request'],
  reserve: ["p_request"],
  page: ["p_after","p_limit","p_request"],
  downloadTarget: ["p_attachment","p_request"],
  receiptLookup: ["p_request"],
  "resolveDestination": ["p_request"],
  "claim": [
    "p_destination",
    "p_fingerprint",
    "p_mode",
    "p_request"
  ],
  "spend": [
    "p_attempt",
    "p_destination",
    "p_fingerprint",
    "p_intent",
    "p_mode",
    "p_operation",
    "p_request"
  ],
  "observe": [
    "p_attempt",
    "p_destination",
    "p_fingerprint",
    "p_generation",
    "p_intent",
    "p_mode",
    "p_operation",
    "p_request",
    "p_result"
  ],
  "storedTarget": [
    "p_attempt",
    "p_destination",
    "p_fingerprint",
    "p_mode",
    "p_request"
  ],
  "publish": [
    "p_attempt",
    "p_bytes",
    "p_destination",
    "p_fingerprint",
    "p_generation",
    "p_mime",
    "p_mode",
    "p_request",
    "p_sha256"
  ],
  "receipt": [
    "p_attempt",
    "p_destination",
    "p_fingerprint",
    "p_mode",
    "p_request"
  ]
} as const;
export type WorkflowSignedOperation=keyof typeof WORKFLOW_SIGNED_FIELDS;
const fail=():never=>{throw Error('WORKFLOW_PROOF_UNAVAILABLE');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const generation=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);
import {parseWorkflowRecoveryCommand} from './workflow-attachment-recovery-contract.ts';
import {parseWorkflowCancellationInput} from './workflow-attachment-cancellation-contract.ts';
export function workflowSignedPayload(op:WorkflowSignedOperation,raw:unknown){
 if(!Object.hasOwn(WORKFLOW_SIGNED_FIELDS,op)||!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const p=raw as Record<string,unknown>;
 const keys=WORKFLOW_SIGNED_FIELDS[op] as readonly string[];
 if(Object.keys(p).sort().join(',')!==keys.join(','))return fail();
 if(isConversationOperation(op))return Object.freeze({p_request:parseConversationCommand(op,p.p_request)});
 if(isAssignmentOperation(op))return Object.freeze({p_request:parseAssignmentCommand(op,p.p_request)});
 if(isStaffOperation(op))return Object.freeze({p_request:parseStaffCommand(op,p.p_request)});
 if(isApplicantOperation(op))return Object.freeze({p_request:parseApplicantCommand(op,p.p_request)});
 if(isOwnerOperation(op))return Object.freeze({p_request:parseOwnerCommand(op,p.p_request)});
 if(op==='admissionReadiness'||op==='admissionConfigure')return Object.freeze({p_request:parseOwnerAdmissionCommand(p.p_request,op==='admissionConfigure')});
 if(op==='closedReservationPage')return Object.freeze({p_request:parseClosedReservationPageInput(p.p_request)});
 if(op==='retireUnspent')return Object.freeze({p_request:parseClosedRetirement(p.p_request)});
 if(op==='detach'||op==='retireClosed')return Object.freeze({p_request:op==='detach'?parseWorkflowDetach(p.p_request):parseClosedRetirement(p.p_request)});
 if(op==='recoveryRecheckApprove'||op==='removalSettle')return Object.freeze({p_request:parseRecoveryContinuationCommand('recoveryRenew',p.p_request)});
 if(op==='recoveryRecheckOpen')return Object.freeze({p_request:parseWorkflowRemovalCommand('removalTarget',p.p_request)});
 if(op==='recoveryRecheckObserve')return Object.freeze({p_request:parseWorkflowRecoveryCommand('recoveryObserve',p.p_request)});
 if(op==='removalEvidence')return Object.freeze({p_request:parseWorkflowRemovalCommand('removalTerminal',p.p_request)});
 if(op==='recoveryCandidates')return Object.freeze({p_request:parseRecoveryCandidateInput(p.p_request)});
 if(op==='recoveryOperators')return Object.freeze({p_request:parseRecoveryOperatorPageInput(p.p_request)});
 if(op==='recoveryJobs'||op==='recoveryAssignedJobs'||op==='recoveryRenew'||op==='removalRenew')return Object.freeze({p_request:parseRecoveryContinuationCommand(op,p.p_request)});
 if(op==='removalApprove'||op==='removalTarget'||op==='removalSpend'||op==='removalTerminal')return Object.freeze({p_request:parseWorkflowRemovalCommand(op,p.p_request)});
 if(op==='recoveryApprove'||op==='recoveryOpen'||op==='recoveryObserve')return Object.freeze({p_request:parseWorkflowRecoveryCommand(op,p.p_request)});
 if(!['resolveDestination','reserve','page','downloadTarget','receiptLookup','cancel','reservationPage'].includes(op)&&(!storageId(p.p_destination)||(p.p_mode!=='byos'&&p.p_mode!=='talaworks_managed')||!hash(p.p_fingerprint)))return fail();
 const request=op==='cancel'?parseWorkflowCancellationInput(p.p_request):op==='reservationPage'?parseWorkflowAttachmentScope(p.p_request):op==='reserve'?parseWorkflowReservationInput(p.p_request):op==='page'||op==='downloadTarget'?parseWorkflowAttachmentReadScope(p.p_request):parseWorkflowTransferRequest(p.p_request);
 if(op==='reserve'){
  const q=parseWorkflowReservationInput(request);
  if(q.bytes>10485760||q.scope.visitRevision>2147483644||q.scope.submissionRevision>2147483644)return fail();
 }
 if((op==='page'||op==='reservationPage')&&(!(p.p_after===null||storageId(p.p_after))||typeof p.p_limit!=='number'||!Number.isSafeInteger(p.p_limit)||p.p_limit<1||p.p_limit>50))return fail();
 if(op==='downloadTarget'&&!storageId(p.p_attachment))return fail();
 for(const k of keys){
  const v=p[k];
  if((k==='p_attempt'||k==='p_operation')&&!storageId(v))return fail();
  if(['p_intent','p_result','p_sha256'].includes(k)&&!hash(v))return fail();
  if((k==='p_generation'||k==='p_provider')&&!generation(v))return fail();
  if(k==='p_sequence'&&(typeof v!=='number'||!Number.isInteger(v)||v<1||v>4))return fail();
  if(k==='p_part_sha1'&&(p.p_sequence===2||p.p_sequence===3?typeof v!=='string'||!/^[a-f0-9]{40}$/.test(v):v!==null))return fail();
  if(k==='p_part_sha256'&&(p.p_sequence===2||p.p_sequence===3?!hash(v):v!==null))return fail();
  if(k==='p_bytes'&&(typeof v!=='number'||!Number.isSafeInteger(v)||v<1||v>(op==='multipartPublish'?10485760:WORKFLOW_SINGLE_LIMIT)||op==='multipartPublish'&&v<=WORKFLOW_SINGLE_LIMIT))return fail();
  if(k==='p_mime'&&!isAttachmentMime(v))return fail();
 }
 return Object.freeze({...p,p_request:request});
}
type Actor=Readonly<{principalId:string;sessionId:string}>;
export type WorkflowSignedCall=Readonly<{operation:string;p_envelope:string;p_signature:string}>;
const encoder=new TextEncoder();
export function createWorkflowProofSigner(key:Uint8Array,clock=Date.now){
 if(!(key instanceof Uint8Array)||key.length!==32||key.every(x=>x===0)||typeof clock!=='function')return fail();
 const copy=new Uint8Array(key);
 const cryptoKey=crypto.subtle.importKey('raw',copy,{name:'HMAC',hash:'SHA-256'},false,['sign']).finally(()=>copy.fill(0));
 return async(op:WorkflowSignedOperation,actor:Actor,raw:unknown):Promise<WorkflowSignedCall>=>{
  if(!storageId(actor?.principalId)||!storageId(actor?.sessionId))return fail();
  const payload=workflowSignedPayload(op,raw),now=Math.floor(clock()/1000);
  if(!Number.isSafeInteger(now)||now<1||now>999999999900)return fail();
  const operation='workflow.'+op;
  const p_envelope=JSON.stringify({version:1,actorId:actor.principalId,sessionId:actor.sessionId,operation,expiresAt:now+60,nonce:crypto.randomUUID(),payload});
  if(encoder.encode(p_envelope).byteLength>workflowEnvelopeLimit(operation))return fail();
  const bytes=new Uint8Array(await crypto.subtle.sign('HMAC',await cryptoKey,encoder.encode('talaworks-workflow-storage-proof-v1\n'+p_envelope)));
  return Object.freeze({operation,p_envelope,p_signature:Array.from(bytes,b=>b.toString(16).padStart(2,'0')).join('')});
 };
}
