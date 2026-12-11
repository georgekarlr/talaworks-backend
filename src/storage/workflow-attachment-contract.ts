// Inactive D3 contract. Never alias a workflow unit to a D2 submission.
import {storageId as id} from './user-storage-repository-scope.ts';
import {isAttachmentMime,type AttachmentMime} from './attachment-formats.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_UNAVAILABLE');};
const integer=(x:unknown,min=1,max=2147483646):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const generation=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
function exact(raw:unknown,keys:readonly string[]):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==[...keys].sort().join(','))return fail();
 return raw as Record<string,unknown>;
}
export type WorkflowAttachmentScope=Readonly<{
 organizationId:string;groupId:string;applicationId:string;visitId:string;stepInstanceId:string;
 submissionId:string;fieldId:string;visitRevision:number;stepRevision:number;submissionRevision:number;
}>;
const scopeKeys=['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','fieldId','visitRevision','stepRevision','submissionRevision'] as const;
export function parseWorkflowAttachmentScope(raw:unknown):WorkflowAttachmentScope{
 const s=exact(raw,scopeKeys);
 if(!id(s.organizationId)||!id(s.groupId)||!id(s.applicationId)||!id(s.visitId)||!id(s.stepInstanceId)||!id(s.submissionId)||!id(s.fieldId)||
 !integer(s.visitRevision)||!integer(s.stepRevision)||!integer(s.submissionRevision))return fail();
 return Object.freeze({organizationId:s.organizationId,groupId:s.groupId,applicationId:s.applicationId,visitId:s.visitId,
 stepInstanceId:s.stepInstanceId,submissionId:s.submissionId,fieldId:s.fieldId,visitRevision:s.visitRevision,
 stepRevision:s.stepRevision,submissionRevision:s.submissionRevision});
}
export function sameWorkflowAttachmentScope(a:WorkflowAttachmentScope,b:WorkflowAttachmentScope){
 return scopeKeys.every(k=>a[k]===b[k]);
}
export type WorkflowReservationInput=Readonly<{scope:WorkflowAttachmentScope;requestKey:string;bytes:number;mime:AttachmentMime;sha256:string}>;
export function parseWorkflowReservationInput(raw:unknown):WorkflowReservationInput{
 const s=exact(raw,['scope','requestKey','bytes','mime','sha256']);
 if(!id(s.requestKey)||!integer(s.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(s.mime)||!hash(s.sha256))return fail();
 return Object.freeze({scope:parseWorkflowAttachmentScope(s.scope),requestKey:s.requestKey,bytes:s.bytes,mime:s.mime,sha256:s.sha256});
}
// Matches the existing D3.6 SQL reservation projection, not an upload ticket.
export function parseWorkflowReservationReceipt(raw:unknown,input:WorkflowReservationInput){
 const v=exact(raw,['reservationId','submissionId','fieldId','visitRevision','stepRevision','submissionRevision','bytes','mime','expiresAt','state']);
 const s=input.scope;
 if(!id(v.reservationId)||v.submissionId!==s.submissionId||v.fieldId!==s.fieldId||
 v.visitRevision!==s.visitRevision+1||v.stepRevision!==s.stepRevision||v.submissionRevision!==s.submissionRevision+1||
 !integer(v.visitRevision)||!integer(v.submissionRevision)||v.bytes!==input.bytes||v.mime!==input.mime||
 !integer(v.expiresAt,1,Number.MAX_SAFE_INTEGER)||v.state!=='reserved')return fail();
 return Object.freeze({reservationId:v.reservationId,submissionId:s.submissionId,fieldId:s.fieldId,
 visitRevision:v.visitRevision,stepRevision:s.stepRevision,submissionRevision:v.submissionRevision,
 bytes:input.bytes,mime:input.mime,expiresAt:v.expiresAt,state:'reserved' as const});
}
export type WorkflowTransferRequest=Readonly<{scope:WorkflowAttachmentScope;reservationId:string}>;
export function parseWorkflowTransferRequest(raw:unknown):WorkflowTransferRequest{
 const v=exact(raw,['scope','reservationId']);
 if(!id(v.reservationId))return fail();
 return Object.freeze({scope:parseWorkflowAttachmentScope(v.scope),reservationId:v.reservationId});
}
// Internal trusted-port shape. Must be produced by a future D3-specific
// database claim/observation path, never by accepting a browser payload.
export type WorkflowStoredTarget=Readonly<{
 scope:WorkflowAttachmentScope;reservationId:string;attemptId:string;actorId:string;sessionId:string;
 destinationId:string;mode:RuntimeDestination['mode'];fingerprint:string;objectId:string;generation:string;
 bytes:number;mime:AttachmentMime;sha256:string;expiresAt:number;state:'stored';
}>;
const targetKeys=['scope','reservationId','attemptId','actorId','sessionId','destinationId','mode','fingerprint','objectId','generation','bytes','mime','sha256','expiresAt','state'] as const;
export function parseWorkflowStoredTarget(raw:unknown,request:WorkflowTransferRequest,actor:Readonly<{principalId:string;sessionId:string}>,manifest:readonly RuntimeDestination[]):WorkflowStoredTarget{
 const v=exact(raw,targetKeys),scope=parseWorkflowAttachmentScope(v.scope);
 if(!sameWorkflowAttachmentScope(scope,request.scope)||v.reservationId!==request.reservationId||
 !id(v.attemptId)||!id(v.actorId)||v.actorId!==actor.principalId||!id(v.sessionId)||v.sessionId!==actor.sessionId||
 !id(v.destinationId)||(v.mode!=='talaworks_managed'&&v.mode!=='byos')||!hash(v.fingerprint)||
 !manifest.some(m=>m.destinationId===v.destinationId&&m.mode===v.mode&&m.fingerprint===v.fingerprint)||
 !id(v.objectId)||!generation(v.generation)||!integer(v.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(v.mime)||
 !hash(v.sha256)||!integer(v.expiresAt,1,Number.MAX_SAFE_INTEGER)||v.state!=='stored')return fail();
 return Object.freeze({scope,reservationId:request.reservationId,attemptId:v.attemptId,actorId:v.actorId,sessionId:v.sessionId,
 destinationId:v.destinationId,mode:v.mode,fingerprint:v.fingerprint,objectId:v.objectId,generation:v.generation,
 bytes:v.bytes,mime:v.mime,sha256:v.sha256,expiresAt:v.expiresAt,state:'stored'});
}
export function sameWorkflowStoredTarget(a:WorkflowStoredTarget,b:WorkflowStoredTarget){
 return sameWorkflowAttachmentScope(a.scope,b.scope)&&targetKeys.every(k=>k==='scope'||a[k]===b[k]);
}
// Proposed future publication receipt. No provider identifiers, original
// filenames, hashes or direct object links. Requires a durable commit.
export function parseWorkflowPublicationReceipt(raw:unknown,target:WorkflowStoredTarget){
 const v=exact(raw,['attachmentId','reservationId','submissionId','fieldId','visitRevision','stepRevision','submissionRevision','bytes','mime','state']),s=target.scope;
 if(!id(v.attachmentId)||v.reservationId!==target.reservationId||v.submissionId!==s.submissionId||v.fieldId!==s.fieldId||
 v.visitRevision!==s.visitRevision+1||v.stepRevision!==s.stepRevision||v.submissionRevision!==s.submissionRevision+1||
 !integer(v.visitRevision)||!integer(v.submissionRevision)||v.bytes!==target.bytes||v.mime!==target.mime||v.state!=='committed')return fail();
 return Object.freeze({attachmentId:v.attachmentId,reservationId:target.reservationId,submissionId:s.submissionId,fieldId:s.fieldId,
 visitRevision:v.visitRevision,stepRevision:s.stepRevision,submissionRevision:v.submissionRevision,
 bytes:target.bytes,mime:target.mime,state:'committed' as const});
}
