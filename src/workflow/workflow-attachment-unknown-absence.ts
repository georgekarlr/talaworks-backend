import {parseWorkflowCleanupUnknownTarget,type WorkflowCleanupUnknownTarget} from './workflow-attachment-cleanup-generation.ts';
import {parseWorkflowAttachmentScope,type WorkflowAttachmentScope} from './workflow-attachments.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_UNKNOWN_ABSENCE_UNCONFIRMED');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
export interface WorkflowUnknownAbsenceRepository{
 // Fresh authorized editable-draft removal intent with a durable write fence,
 // settled single attempt and no possibility of late writes, multipart or
 // accepted evidence. Exact target; missing generation is not settlement.
 settledRemoval(scope:WorkflowAttachmentScope,reservationId:string):Promise<unknown>;
 // Atomically reauthorize and compare all identity/fence conditions again.
 // Record a separate immutable unknown-generation absence marker, not a
 // fabricated generation, revision change or capacity release.
 recordUnknownAbsent(target:WorkflowCleanupUnknownTarget):Promise<unknown>;
 // Fresh authorized historical lookup. Null is authoritative absence of a
 // marker, never denial or an uncertain lookup. No mutation.
 lookupUnknownAbsent(target:WorkflowCleanupUnknownTarget):Promise<unknown>;
}
export interface WorkflowUnknownAbsenceStore{
 readonly destinationId:string;
 // Must positively establish absence of ALL physical versions and unfinished
 // writes for this object in its exact bound namespace. A 404, empty/incomplete
 // listing, hidden versions or unresolved provider write cannot prove this.
 // Read only; never remove or create an object. The concrete proof adapter
 // and persistent late-write fence require independent provider validation.
 verifyNamespaceAbsent(target:WorkflowCleanupUnknownTarget,signal:AbortSignal):Promise<unknown>;
}
export type WorkflowUnknownAbsenceBinding={destinationId:string;mode:'talaworks_managed'|'byos';fingerprint:string;store:WorkflowUnknownAbsenceStore};
// Validate only the distinct unknown-generation marker, not current state.
export function parseWorkflowUnknownAbsenceMarker(raw:unknown,target:WorkflowCleanupUnknownTarget){
 target=parseWorkflowCleanupUnknownTarget(target,target.scope,target.reservationId);
 const p=obj(raw,'state,target');
 if(p.state!=='verified_absent_without_generation'||JSON.stringify(parseWorkflowCleanupUnknownTarget(p.target,target.scope,target.reservationId))!==JSON.stringify(target))return fail();
 return Object.freeze({status:'verified_absent_without_generation' as const,capacityReleased:false as const});
}
// Separate private candidate: no deletion, generation inference, release,
// automatic retry, multipart or frozen-visit erasure. A marker is historical
// evidence only. The repository must revalidate the fence before future release.
export function createWorkflowUnknownAbsenceConfirmation(repo:WorkflowUnknownAbsenceRepository,binding:WorkflowUnknownAbsenceBinding){
 const bound=Object.freeze({...binding});
 if(!id(bound.destinationId)||(bound.mode!=='talaworks_managed'&&bound.mode!=='byos')||typeof bound.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(bound.fingerprint)||bound.store.destinationId!==bound.destinationId)return fail();
 let used=false;
 function active(signal:AbortSignal){if(signal.aborted||bound.store.destinationId!==bound.destinationId)return fail();}
 function bind(t:WorkflowCleanupUnknownTarget){if(t.destinationId!==bound.destinationId||t.mode!==bound.mode||t.fingerprint!==bound.fingerprint)return fail();return t;}
 return {
  async confirm(expected:WorkflowAttachmentScope,reservationId:string,signal:AbortSignal){
   if(used)return fail();used=true;
   try{
    const scope=parseWorkflowAttachmentScope(expected);if(!id(reservationId))return fail();
    async function read(){
     active(signal);const p=obj(await repo.settledRemoval({...scope},reservationId),'target,writeState');active(signal);
     if(p.writeState!=='settled_unknown')return fail();
     return bind(parseWorkflowCleanupUnknownTarget(p.target,scope,reservationId));
    }
    const pinned=await read();
    active(signal);const proof=obj(await bound.store.verifyNamespaceAbsent(pinned,signal),'objectId,state,transferAttemptId');active(signal);
    if(proof.state!=='verified_namespace_absent'||proof.objectId!==pinned.objectId||proof.transferAttemptId!==pinned.transferAttemptId)return fail();
    if(JSON.stringify(await read())!==JSON.stringify(pinned))return fail();
    active(signal);const ack=await repo.recordUnknownAbsent(pinned);active(signal);return parseWorkflowUnknownAbsenceMarker(ack,pinned);
   }catch{return fail();}
  },
  // Trusted historical target only; lookup never verifies again or writes.
  async recover(raw:WorkflowCleanupUnknownTarget,signal:AbortSignal){
   try{
    active(signal);const pinned=bind(parseWorkflowCleanupUnknownTarget(raw,raw.scope,raw.reservationId));
    const ack=await repo.lookupUnknownAbsent(pinned);active(signal);return ack===null?null:parseWorkflowUnknownAbsenceMarker(ack,pinned);
   }catch{return fail();}
  }
 };
}
