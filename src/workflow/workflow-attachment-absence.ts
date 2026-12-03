import {parseWorkflowAttachmentScope,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import type {ObjectGeneration} from '../storage/private-object-store.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_ABSENCE_UNCONFIRMED');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const mode=(v:unknown):v is 'talaworks_managed'|'byos'=>v==='talaworks_managed'||v==='byos';
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
export type WorkflowAbsenceTarget=Readonly<{scope:Readonly<WorkflowAttachmentScope>;reservationId:string;fieldId:string;cleanupKey:string;transferAttemptId:string;destinationId:string;mode:'talaworks_managed'|'byos';fingerprint:string;objectId:string;generation:string;state:'removal_pending'}>;
export interface WorkflowAbsenceRepository{
 // Freshly authorized, durable removal intent; exact current scope and known
 // generation. Deny unresolved writes, live accepted evidence and unsafe
 // cleanup races. Visibility or expiry alone never authorizes removal.
 target(scope:WorkflowAttachmentScope,reservationId:string):Promise<unknown>;
 // Atomically reauthorize and compare the entire target under canonical
 // locks, including removal intent and no concurrent write. Record one
 // immutable absence marker only; do not release capacity or change revisions.
 recordVerifiedAbsent(target:WorkflowAbsenceTarget):Promise<unknown>;
}
export interface WorkflowAbsenceStore{
 readonly destinationId:string;
 // Read-only positive proof of absence in the exact bound physical namespace,
 // including other generations for this object. Generic 404, timeout, unknown
 // write/finish outcome or incomplete listing is NOT proof. Never delete here.
 verifyAbsent(ref:Readonly<ObjectGeneration>,signal:AbortSignal):Promise<'verified_absent'|'unknown'>;
}
export type WorkflowAbsenceBinding={destinationId:string;mode:'talaworks_managed'|'byos';fingerprint:string;store:WorkflowAbsenceStore};
export function parseWorkflowAbsenceTarget(raw:unknown,scope:WorkflowAttachmentScope,reservationId:string):WorkflowAbsenceTarget{
 scope=parseWorkflowAttachmentScope(scope);
 const p=obj(raw,'cleanupKey,destinationId,fieldId,fingerprint,generation,mode,objectId,reservationId,scope,state,transferAttemptId'),actual=parseWorkflowAttachmentScope(p.scope);
 if(JSON.stringify(actual)!==JSON.stringify(scope)||!id(reservationId)||p.reservationId!==reservationId||!id(p.fieldId)||!id(p.cleanupKey)||!id(p.transferAttemptId)||!id(p.destinationId)||!mode(p.mode)||!hash(p.fingerprint)||!id(p.objectId)||typeof p.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(p.generation)||p.state!=='removal_pending')return fail();
 return Object.freeze({scope:Object.freeze(actual),reservationId,fieldId:p.fieldId,cleanupKey:p.cleanupKey,transferAttemptId:p.transferAttemptId,destinationId:p.destinationId,mode:p.mode,fingerprint:p.fingerprint,objectId:p.objectId,generation:p.generation,state:'removal_pending'});
}
// Historical marker evidence is not a statement about current quota or state.
export function parseWorkflowAbsenceMarker(raw:unknown,expected:WorkflowAbsenceTarget):WorkflowAbsenceTarget{
 const pinned=parseWorkflowAbsenceTarget(expected,expected.scope,expected.reservationId);
 const ack=obj(raw,'state,target');
 const actual=parseWorkflowAbsenceTarget(ack.target,pinned.scope,pinned.reservationId);
 if(ack.state!=='verified_absent'||JSON.stringify(actual)!==JSON.stringify(pinned))return fail();
 return actual;
}
// Private known-generation verification-only candidate. No provider deletion,
// unknown-generation recovery, automatic retry, quota release or public route.
// A lost marker acknowledgement is unconfirmed; future explicit lookup may
// recover it. The repository, not this coordinator, establishes durable truth.
export function createWorkflowAttachmentAbsenceConfirmation(repo:WorkflowAbsenceRepository,binding:WorkflowAbsenceBinding){
 const bound=Object.freeze({...binding});
 if(!id(bound.destinationId)||!mode(bound.mode)||!hash(bound.fingerprint)||bound.store.destinationId!==bound.destinationId)return fail();
 let used=false;
 return async(expected:WorkflowAttachmentScope,reservationId:string,signal:AbortSignal):Promise<{status:'verified_absent';capacityReleased:false}>=>{
  if(used)return fail();used=true;
  try{
   const scope=parseWorkflowAttachmentScope(expected);
   if(!id(reservationId)||signal.aborted)return fail();
   const pinned=parseWorkflowAbsenceTarget(await repo.target({...scope},reservationId),scope,reservationId);
   if(signal.aborted||pinned.destinationId!==bound.destinationId||pinned.mode!==bound.mode||pinned.fingerprint!==bound.fingerprint||bound.store.destinationId!==bound.destinationId)return fail();
   const ref=Object.freeze({objectId:pinned.objectId,generation:pinned.generation});
   if(await bound.store.verifyAbsent(ref,signal)!=='verified_absent'||signal.aborted)return fail();
   const ack=await repo.recordVerifiedAbsent(pinned);
   if(signal.aborted)return fail();
   parseWorkflowAbsenceMarker(ack,pinned);
   return {status:'verified_absent',capacityReleased:false};
  }catch{return fail();}
 };
}
