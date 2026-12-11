// Closed D3 transaction contract; no signer, credential, transport or
// ordinary user-storage operation registration. Trusted internal ports only.
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import {storageId as id} from './user-storage-repository-scope.ts';
import {isAttachmentMime,type AttachmentMime} from './attachment-formats.ts';
import {parseWorkflowTransferRequest,parseWorkflowStoredTarget,parseWorkflowPublicationReceipt,type WorkflowTransferRequest,type WorkflowStoredTarget} from './workflow-attachment-contract.ts';
import type {WorkflowPublicationEvidence} from './workflow-attachment-publication.ts';
export const WORKFLOW_SINGLE_LIMIT=5_000_000;
export const WORKFLOW_PRIVATE_OPERATIONS=Object.freeze(['claim','spend','observe','storedTarget','publish'] as const);
type Operation=typeof WORKFLOW_PRIVATE_OPERATIONS[number];
const fail=():never=>{throw Error('WORKFLOW_TRANSACTION_UNCONFIRMED');};
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const generation=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const exact=(x:unknown,keys:string):Record<string,unknown>=>{
 if(!x||typeof x!=='object'||Array.isArray(x)||Object.keys(x).sort().join(',')!==keys)return fail();
 return x as Record<string,unknown>;
};
export type WorkflowClaim=Readonly<{
 request:WorkflowTransferRequest;attemptId:string;actorId:string;sessionId:string;destinationId:string;
 mode:RuntimeDestination['mode'];fingerprint:string;objectId:string;bytes:number;mime:AttachmentMime;sha256:string;expiresAt:number;
}>;
export function parseWorkflowClaim(raw:unknown,request:WorkflowTransferRequest,actor:VerifiedActor,manifest:readonly RuntimeDestination[]):WorkflowClaim{
 const v=exact(raw,'actorId,attemptId,bytes,destinationId,expiresAt,fingerprint,mime,mode,objectId,request,sessionId,sha256');
 const p=parseWorkflowTransferRequest(v.request);
 if(p.reservationId!==request.reservationId||Object.keys(request.scope).some(k=>p.scope[k as keyof typeof p.scope]!==request.scope[k as keyof typeof p.scope])||
 !id(v.attemptId)||!id(v.actorId)||v.actorId!==actor.principalId||!id(v.sessionId)||v.sessionId!==actor.sessionId||
 !id(v.destinationId)||(v.mode!=='byos'&&v.mode!=='talaworks_managed')||!hash(v.fingerprint)||
 !manifest.some(m=>m.destinationId===v.destinationId&&m.mode===v.mode&&m.fingerprint===v.fingerprint)||
 !id(v.objectId)||typeof v.bytes!=='number'||!Number.isSafeInteger(v.bytes)||v.bytes<1||v.bytes>WORKFLOW_SINGLE_LIMIT||
 !isAttachmentMime(v.mime)||!hash(v.sha256)||typeof v.expiresAt!=='number'||!Number.isSafeInteger(v.expiresAt)||v.expiresAt<=Date.now())return fail();
 return Object.freeze({request:p,attemptId:v.attemptId,actorId:v.actorId,sessionId:v.sessionId,destinationId:v.destinationId,
 mode:v.mode,fingerprint:v.fingerprint,objectId:v.objectId,bytes:v.bytes,mime:v.mime,sha256:v.sha256,expiresAt:v.expiresAt});
}
export type WorkflowDispatchIntent=Readonly<{attemptId:string;operationId:string;intentDigest:string}>;
export function parseWorkflowDispatchIntent(raw:unknown,claim:WorkflowClaim):WorkflowDispatchIntent{
 const v=exact(raw,'attemptId,intentDigest,operationId');
 if(v.attemptId!==claim.attemptId||!id(v.operationId)||!hash(v.intentDigest))return fail();
 return Object.freeze({attemptId:claim.attemptId,operationId:v.operationId,intentDigest:v.intentDigest});
}
export type WorkflowObservation=Readonly<{attemptId:string;operationId:string;intentDigest:string;destinationId:string;generation:string;resultDigest:string}>;
export function parseWorkflowObservation(raw:unknown,claim:WorkflowClaim,intent:WorkflowDispatchIntent):WorkflowObservation{
 const v=exact(raw,'attemptId,destinationId,generation,intentDigest,operationId,resultDigest');
 if(v.attemptId!==claim.attemptId||intent.attemptId!==claim.attemptId||v.operationId!==intent.operationId||v.intentDigest!==intent.intentDigest||
 v.destinationId!==claim.destinationId||!generation(v.generation)||!hash(v.resultDigest))return fail();
 return Object.freeze({...intent,destinationId:claim.destinationId,generation:v.generation,resultDigest:v.resultDigest});
}
export function parseWorkflowStoredObservation(raw:unknown,claim:WorkflowClaim,observation:WorkflowObservation,actor:VerifiedActor,manifest:readonly RuntimeDestination[]):WorkflowStoredTarget{
 const t=parseWorkflowStoredTarget(raw,claim.request,actor,manifest);
 if(t.attemptId!==claim.attemptId||t.destinationId!==claim.destinationId||t.objectId!==claim.objectId||t.mode!==claim.mode||
 t.fingerprint!==claim.fingerprint||t.bytes!==claim.bytes||t.mime!==claim.mime||t.sha256!==claim.sha256||t.expiresAt!==claim.expiresAt||
 observation.attemptId!==claim.attemptId||observation.destinationId!==claim.destinationId||t.generation!==observation.generation||
 t.expiresAt<=Date.now())return fail();
 return t;
}
// Proposed private server-owned transaction interfaces. All acknowledgments
// require committed SQL results. None of these ports is registered or supplied
// by this module; a boolean from an arbitrary caller is not authorization.
export type WorkflowPrivateTransactionPorts=Readonly<{
 claim:(request:WorkflowTransferRequest,signal:AbortSignal)=>Promise<unknown>;
 spend:(claim:WorkflowClaim,intent:WorkflowDispatchIntent,signal:AbortSignal)=>Promise<true>;
 observe:(claim:WorkflowClaim,observation:WorkflowObservation,signal:AbortSignal)=>Promise<true>;
 storedTarget:(request:WorkflowTransferRequest,signal:AbortSignal)=>Promise<unknown>;
 publish:(evidence:WorkflowPublicationEvidence,signal:AbortSignal)=>Promise<unknown>;
}>;
export type WorkflowPrivateOperation=Operation;
export {parseWorkflowPublicationReceipt};
