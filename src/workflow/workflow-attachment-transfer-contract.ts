import {parseWorkflowAttachmentScope,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import type {preflightNewWorkflowAttachment} from './workflow-attachment-preflight.ts';
import {isAttachmentMime,type AttachmentMime} from '../storage/attachment-formats.ts';
import {MAX_STAGED_BYTES,verifyStagedObject} from '../storage/staged-object-verifier.ts';
import type {PrivateObjectStore} from '../storage/private-object-store.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_TRANSFER_UNCONFIRMED');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const integer=(v:unknown,min:number,max:number):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=min&&v<=max;
function obj(raw:unknown,keys:string):Record<string,unknown>{if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();return raw as Record<string,unknown>;}
type Request=ReturnType<typeof preflightNewWorkflowAttachment>;
export function parseWorkflowReservationRequest(raw:unknown):Request{
 const p=obj(raw,'bytes,fieldId,mime,requestKey,scope,sha256'),scope=parseWorkflowAttachmentScope(p.scope);
 if(!id(p.fieldId)||!id(p.requestKey)||!integer(p.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(p.mime)||!hash(p.sha256)||scope.visitRevision===2147483647||scope.submissionRevision===2147483647)return fail();
 return {scope,fieldId:p.fieldId,requestKey:p.requestKey,bytes:p.bytes,mime:p.mime,sha256:p.sha256};
}
export type WorkflowReservationReceipt={reservationId:string;submissionId:string;fieldId:string;visitRevision:number;stepRevision:number;submissionRevision:number;bytes:number;mime:AttachmentMime;expiresAt:number;state:'reserved'};
// Strictly match the original authorized preflight; no receipt field can
// substitute for a server-held request or grant access to an object.
export function parseWorkflowReservationReceipt(raw:unknown,expected:Request):WorkflowReservationReceipt{
 const e=parseWorkflowReservationRequest(expected),p=obj(raw,'bytes,expiresAt,fieldId,mime,reservationId,state,stepRevision,submissionId,submissionRevision,visitRevision');
 if(!id(p.reservationId)||p.submissionId!==e.scope.submissionId||p.fieldId!==e.fieldId||p.visitRevision!==e.scope.visitRevision+1||p.stepRevision!==e.scope.stepRevision||p.submissionRevision!==e.scope.submissionRevision+1||p.bytes!==e.bytes||p.mime!==e.mime||!integer(p.expiresAt,1,Number.MAX_SAFE_INTEGER)||p.state!=='reserved')return fail();
 return {reservationId:p.reservationId,submissionId:e.scope.submissionId,fieldId:e.fieldId,visitRevision:e.scope.visitRevision+1,stepRevision:e.scope.stepRevision,submissionRevision:e.scope.submissionRevision+1,bytes:e.bytes,mime:e.mime,expiresAt:p.expiresAt,state:'reserved'};
}
type Mode='talaworks_managed'|'byos';
export type WorkflowReadBinding={destinationId:string;mode:Mode;fingerprint:string;store:Pick<PrivateObjectStore,'destinationId'|'reader'>};
export type WorkflowStoredTarget={scope:WorkflowAttachmentScope;reservationId:string;fieldId:string;requestKey:string;transferAttemptId:string;destinationId:string;mode:Mode;fingerprint:string;objectId:string;generation:string;bytes:number;mime:AttachmentMime;sha256:string;expiresAt:number;state:'stored'};
// Each repository status MUST freshly authorize the pinned applicant/session,
// exact current scope, durable claim/generation, visible field, and absence of
// cleanup/freeze. No implementation or database grant in this increment.
export interface WorkflowStoredRepository{status(scope:WorkflowAttachmentScope,reservationId:string):Promise<unknown>;}
function sameScope(a:WorkflowAttachmentScope,b:WorkflowAttachmentScope){return (Object.keys(a) as (keyof WorkflowAttachmentScope)[]).every(k=>a[k]===b[k]);}
export type WorkflowTransferClaim=Omit<WorkflowStoredTarget,'generation'|'state'>&{state:'claimed'};
function targetIdentity(p:Record<string,unknown>,scope:WorkflowAttachmentScope,e:Request,r:WorkflowReservationReceipt):Omit<WorkflowStoredTarget,'generation'|'state'>{
 const actual=parseWorkflowAttachmentScope(p.scope);
 if(!sameScope(actual,scope)||p.reservationId!==r.reservationId||p.fieldId!==e.fieldId||p.requestKey!==e.requestKey||p.bytes!==e.bytes||p.mime!==e.mime||p.sha256!==e.sha256||p.expiresAt!==r.expiresAt||!id(p.transferAttemptId)||!id(p.destinationId)||!hash(p.fingerprint)||(p.mode!=='talaworks_managed'&&p.mode!=='byos')||!id(p.objectId))return fail();
 return {scope:actual,reservationId:r.reservationId,fieldId:e.fieldId,requestKey:e.requestKey,transferAttemptId:p.transferAttemptId,destinationId:p.destinationId,mode:p.mode,fingerprint:p.fingerprint,objectId:p.objectId,bytes:e.bytes,mime:e.mime,sha256:e.sha256,expiresAt:r.expiresAt};
}
function stored(raw:unknown,scope:WorkflowAttachmentScope,e:Request,r:WorkflowReservationReceipt):WorkflowStoredTarget{
 const p=obj(raw,'bytes,destinationId,expiresAt,fieldId,fingerprint,generation,mime,mode,objectId,requestKey,reservationId,scope,sha256,state,transferAttemptId');
 if(p.state!=='stored'||typeof p.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(p.generation))return fail();
 return {...targetIdentity(p,scope,e,r),generation:p.generation,state:'stored'};
}
// Normalize exact claim and stored responses against the original reservation.
export function parseWorkflowTransferClaim(raw:unknown,original:Request,rawReceipt:unknown):WorkflowTransferClaim{
 const e=parseWorkflowReservationRequest(original),r=parseWorkflowReservationReceipt(rawReceipt,e);
 const p=obj(raw,'bytes,destinationId,expiresAt,fieldId,fingerprint,mime,mode,objectId,requestKey,reservationId,scope,sha256,state,transferAttemptId');
 if(p.state!=='claimed')return fail();
 return {...targetIdentity(p,{...e.scope,visitRevision:r.visitRevision,stepRevision:r.stepRevision,submissionRevision:r.submissionRevision},e,r),state:'claimed'};
}
export function parseWorkflowStoredTarget(raw:unknown,original:Request,rawReceipt:unknown):WorkflowStoredTarget{
 const e=parseWorkflowReservationRequest(original),r=parseWorkflowReservationReceipt(rawReceipt,e);
 return stored(raw,{...e.scope,visitRevision:r.visitRevision,stepRevision:r.stepRevision,submissionRevision:r.submissionRevision},e,r);
}
// Read-only integrity evidence, never a commit receipt or permission to
// release capacity. The binding list must come from trusted server config.
// For this candidate the stored target must still use the exact post-reserve
// revisions. Future claim integration must explicitly define any revision change.
export function createWorkflowAttachmentReadback(repo:WorkflowStoredRepository,bindings:readonly WorkflowReadBinding[],now=Date.now){
 if(!bindings.length||bindings.length>32||new Set(bindings.map(b=>b.destinationId)).size!==bindings.length)return fail();
 const bound=bindings.map(b=>{if(!id(b.destinationId)||!hash(b.fingerprint)||(b.mode!=='talaworks_managed'&&b.mode!=='byos')||b.store.destinationId!==b.destinationId)return fail();return {...b};});
 return async (original:Request,rawReceipt:unknown,signal:AbortSignal):Promise<WorkflowStoredTarget>=>{
  try{
   const e=parseWorkflowReservationRequest(original),r=parseWorkflowReservationReceipt(rawReceipt,e),scope={...e.scope,visitRevision:r.visitRevision,stepRevision:r.stepRevision,submissionRevision:r.submissionRevision};
   const live=()=>{const t=now();if(signal.aborted||!Number.isFinite(t)||t>=r.expiresAt)return fail();};
   async function status(){live();const s=stored(await repo.status({...scope},r.reservationId),scope,e,r);live();return s;}
   const first=await status(),binding=bound.find(b=>b.destinationId===first.destinationId&&b.mode===first.mode&&b.fingerprint===first.fingerprint);
   if(!binding||binding.store.destinationId!==first.destinationId)return fail();
   live();
   await verifyStagedObject({objectId:first.objectId,expectedBytes:first.bytes,expectedSha256:first.sha256,expectedMime:first.mime,allowedMimeTypes:[first.mime],expiresAt:first.expiresAt},binding.store.reader({objectId:first.objectId,generation:first.generation}),now,signal);
   live();const second=await status();
   if(JSON.stringify(first)!==JSON.stringify(second))return fail();
   live();return first;
  }catch{return fail();}
 };
}
