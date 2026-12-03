import {parseWorkflowAttachmentScope,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import {parseWorkflowAbsenceTarget,type WorkflowAbsenceTarget} from './workflow-attachment-absence.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_CLEANUP_GENERATION_UNCONFIRMED');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
export type WorkflowCleanupUnknownTarget=Readonly<Omit<WorkflowAbsenceTarget,'generation'>&{generation:null}>;
export interface WorkflowCleanupGenerationRepository{
 // Fresh authorization for editable-draft removal intent and exact scope.
 // Require durable write fence, settled SINGLE transfer attempt, no late
 // provider write, no multipart session, and no live accepted evidence.
 // Expiry, hidden field or a null generation alone proves none of these.
 settledRemoval(scope:WorkflowAttachmentScope,reservationId:string):Promise<unknown>;
 // Atomically reauthorize and compare the whole settled target and fence;
 // record the recovered generation for removal ONLY, never revive upload,
 // record absence, change revisions, delete or release capacity.
 recordCleanupGeneration(target:WorkflowCleanupUnknownTarget,generation:string):Promise<unknown>;
}
export interface WorkflowCleanupGenerationStore{
 readonly destinationId:string;
 // Authenticated, complete read-only discovery in the exact bound namespace.
 // A unique generation must be positively attributable to this exact settled
 // attempt, not just a matching filename, object ID, digest or list result.
 // Absent, ambiguous, incomplete, foreign or unknown is NOT positive proof.
 discoverForRemoval(target:WorkflowCleanupUnknownTarget,signal:AbortSignal):Promise<unknown>;
}
export type WorkflowCleanupGenerationBinding={destinationId:string;mode:'talaworks_managed'|'byos';fingerprint:string;store:WorkflowCleanupGenerationStore};
export function parseWorkflowCleanupUnknownTarget(raw:unknown,expected:WorkflowAttachmentScope,reservationId:string):WorkflowCleanupUnknownTarget{
 expected=parseWorkflowAttachmentScope(expected);
 const p=obj(raw,'cleanupKey,destinationId,fieldId,fingerprint,generation,mode,objectId,reservationId,scope,state,transferAttemptId'),scope=parseWorkflowAttachmentScope(p.scope);
 if(JSON.stringify(scope)!==JSON.stringify(expected)||!id(reservationId)||p.reservationId!==reservationId||!id(p.fieldId)||!id(p.cleanupKey)||!id(p.transferAttemptId)||!id(p.destinationId)||!id(p.objectId)||(p.mode!=='talaworks_managed'&&p.mode!=='byos')||typeof p.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(p.fingerprint)||p.generation!==null||p.state!=='removal_pending')return fail();
 return Object.freeze({scope:Object.freeze(scope),reservationId,fieldId:p.fieldId,cleanupKey:p.cleanupKey,transferAttemptId:p.transferAttemptId,destinationId:p.destinationId,mode:p.mode,fingerprint:p.fingerprint,objectId:p.objectId,generation:null,state:'removal_pending'});
}
// Private candidate. Unlike live recovery, does not require an unexpired or
// visible upload. This is NOT frozen-visit erasure, a deletion authorization,
// an absence marker or a release receipt. No automatic retry after lost ack.
export function createWorkflowCleanupGenerationRecovery(repo:WorkflowCleanupGenerationRepository,binding:WorkflowCleanupGenerationBinding){
 const bound=Object.freeze({...binding});
 if(!id(bound.destinationId)||(bound.mode!=='talaworks_managed'&&bound.mode!=='byos')||typeof bound.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(bound.fingerprint)||bound.store.destinationId!==bound.destinationId)return fail();
 let used=false;
 return async(expected:WorkflowAttachmentScope,reservationId:string,signal:AbortSignal):Promise<{status:'removal_pending';generationRecovered:true;capacityReleased:false}>=>{
  if(used)return fail();used=true;
  try{
   const scope=parseWorkflowAttachmentScope(expected);
   if(!id(reservationId))return fail();
   const active=()=>{if(signal.aborted||bound.store.destinationId!==bound.destinationId)return fail();};
   async function read(){
    active();const raw=await repo.settledRemoval({...scope},reservationId);active();
    const p=obj(raw,'target,writeState');
    if(p.writeState!=='settled_unknown')return fail();
    const t=parseWorkflowCleanupUnknownTarget(p.target,scope,reservationId);
    if(t.destinationId!==bound.destinationId||t.mode!==bound.mode||t.fingerprint!==bound.fingerprint)return fail();
    return t;
   }
   const pinned=await read();
   const evidence=obj(await bound.store.discoverForRemoval(pinned,signal),'generation,objectId,state,transferAttemptId');active();
   if(evidence.state!=='unique_verified_generation'||evidence.objectId!==pinned.objectId||evidence.transferAttemptId!==pinned.transferAttemptId||typeof evidence.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(evidence.generation))return fail();
   const generation=evidence.generation;
   if(JSON.stringify(await read())!==JSON.stringify(pinned))return fail();
   active();const ack=await repo.recordCleanupGeneration(pinned,generation);active();
   const actual=parseWorkflowAbsenceTarget(ack,scope,reservationId),wanted=parseWorkflowAbsenceTarget({...pinned,generation},scope,reservationId);
   if(JSON.stringify(actual)!==JSON.stringify(wanted))return fail();
   return {status:'removal_pending',generationRecovered:true,capacityReleased:false};
  }catch{return fail();}
 };
}
