import {createHash} from 'node:crypto';
import {parseWorkflowReservationRequest,parseWorkflowReservationReceipt,parseWorkflowStoredTarget,parseWorkflowTransferClaim,createWorkflowAttachmentReadback,type WorkflowStoredRepository,type WorkflowStoredTarget,type WorkflowReadBinding,type WorkflowTransferClaim} from './workflow-attachment-transfer-contract.ts';
import {hasWorkflowAttachmentRevisionHeadroom,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import type {PrivateObjectStore,ObjectGeneration} from '../storage/private-object-store.ts';
import {MAX_STAGED_BYTES,type StagedReservation} from '../storage/staged-object-verifier.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_TRANSFER_UNCONFIRMED');};
type Request=ReturnType<typeof parseWorkflowReservationRequest>;
export type {WorkflowTransferClaim} from './workflow-attachment-transfer-contract.ts';
export type WorkflowTransferBinding=Omit<WorkflowReadBinding,'store'>&{store:PrivateObjectStore};
export interface WorkflowTransferRepository extends WorkflowStoredRepository{
 // A committed, single-use claim; never return an old claim as permission to put.
 // Pin actor/session, current scope, field visibility, binding and absence of cleanup.
 claim(scope:WorkflowAttachmentScope,reservationId:string):Promise<unknown>;
 // Record exact known generation even if caller is cancelled after provider write.
 // Repository must reject conflicting evidence and never resurrect a released row.
 recordStored(claim:WorkflowTransferClaim,ref:ObjectGeneration):Promise<unknown>;
}
function generation(raw:unknown,objectId:string):ObjectGeneration{
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const p=raw as Record<string,unknown>;
 if(Object.keys(p).sort().join(',')!=='generation,objectId'||p.objectId!==objectId||typeof p.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(p.generation))return fail();
 return {objectId,generation:p.generation};
}
// Private single-operation coordinator. Cross-process single-use is a durable
// repository invariant, not this in-memory guard. No automatic retry, commit,
// deletion or release. A failure after claim remains unresolved and charged.
export function createWorkflowAttachmentTransfer(repo:WorkflowTransferRepository,bindings:readonly WorkflowTransferBinding[],now=Date.now){
 const bound=bindings.map(b=>({destinationId:b.destinationId,mode:b.mode,fingerprint:b.fingerprint,store:b.store}));
 // Validate trusted manifest once using the existing readback factory.
 createWorkflowAttachmentReadback(repo,bound,now);
 let used=false;
 return async(original:Request,rawReceipt:unknown,input:Uint8Array,signal:AbortSignal):Promise<WorkflowStoredTarget>=>{
  if(used)return fail();used=true;
  try{
   const e=parseWorkflowReservationRequest(original),r=parseWorkflowReservationReceipt(rawReceipt,e);
   if(!hasWorkflowAttachmentRevisionHeadroom(e.scope))return fail();
   const scope={...e.scope,visitRevision:r.visitRevision,stepRevision:r.stepRevision,submissionRevision:r.submissionRevision};
   const live=()=>{const t=now();if(signal.aborted||!Number.isFinite(t)||t>=r.expiresAt)return fail();};
   live();if(!(input instanceof Uint8Array)||input.byteLength!==e.bytes||input.byteLength>MAX_STAGED_BYTES)return fail();
   const bytes=Buffer.from(input);
   if(createHash('sha256').update(bytes).digest('hex')!==e.sha256)return fail();
   const c=parseWorkflowTransferClaim(await repo.claim({...scope},r.reservationId),e,r);
   const binding=bound.find(b=>b.destinationId===c.destinationId&&b.mode===c.mode&&b.fingerprint===c.fingerprint);
   if(!binding||binding.store.destinationId!==c.destinationId)return fail();
   const reservation:StagedReservation={objectId:c.objectId,expectedBytes:c.bytes,expectedSha256:c.sha256,expectedMime:c.mime,allowedMimeTypes:[c.mime],expiresAt:c.expiresAt};
   live();const ref=generation(await binding.store.put(reservation,bytes,signal),c.objectId);
   // Do NOT check abort/expiry before persisting known generation. Otherwise a
   // cancelled write can lose its only positive provider evidence.
   const expected:WorkflowStoredTarget={...c,generation:ref.generation,state:'stored'};
   const marked=parseWorkflowStoredTarget(await repo.recordStored({...c,scope:{...c.scope}},{...ref}),e,r);
   // Compare canonical normalized targets, not input property order.
   const pinned=parseWorkflowStoredTarget(expected,e,r);
   if(JSON.stringify(marked)!==JSON.stringify(pinned))return fail();
   live();
   // Both authorized status reads must match the exact stored marker, not
   // merely each other. Reuse the bounded D2 integrity verifier via readback.
   const reader=createWorkflowAttachmentReadback({async status(s,id){
    const actual=parseWorkflowStoredTarget(await repo.status(s,id),e,r);
    if(JSON.stringify(actual)!==JSON.stringify(pinned))return fail();
    return actual;
   }},bound,now);
   return await reader(e,r,signal);
  }catch{return fail();}
 };
}
