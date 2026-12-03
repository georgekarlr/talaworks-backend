import {parseWorkflowReservationRequest,parseWorkflowReservationReceipt,parseWorkflowTransferClaim,parseWorkflowStoredTarget,type WorkflowTransferClaim,type WorkflowStoredTarget,type WorkflowReadBinding} from './workflow-attachment-transfer-contract.ts';
import {hasWorkflowAttachmentRevisionHeadroom} from './workflow-attachments.ts';
import {verifyStagedObject} from '../storage/staged-object-verifier.ts';
import type {ObjectGeneration} from '../storage/private-object-store.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_GENERATION_UNCONFIRMED');};
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
export interface WorkflowGenerationRecoveryRepository{
 // Fresh authorization; require live exact draft/claim, visible field,
 // no freeze/removal/other write, and durable proof of settled write outcome.
 // Timeout or process death alone is NOT proof that a write cannot still land.
 settledClaim(claim:Readonly<WorkflowTransferClaim>):Promise<unknown>;
 // Atomically reauthorize and compare settled claim + fence under locks;
 // record one immutable generation only, never commit or release capacity.
 recordRecoveredGeneration(claim:Readonly<WorkflowTransferClaim>,ref:Readonly<ObjectGeneration>):Promise<unknown>;
}
export type WorkflowGenerationRecoveryBinding=Omit<WorkflowReadBinding,'store'>&{store:WorkflowReadBinding['store']&{
 // Read-only, authenticated complete discovery in the exact bound namespace.
 // Return a unique positive generation attributable to the settled claim;
 // absent, ambiguous, partial or unknown evidence must not return a match.
 discover(claim:Readonly<WorkflowTransferClaim>,signal:AbortSignal):Promise<unknown>;
}};
// Live single-attempt recovery only; no provider put/delete, absence proof,
// expired/frozen cleanup or automatic retry. A marker is not a commit receipt.
export function createWorkflowAttachmentGenerationRecovery(repo:WorkflowGenerationRecoveryRepository,binding:WorkflowGenerationRecoveryBinding,now=Date.now){
 const bound=Object.freeze({...binding});
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(bound.destinationId)||!/^[a-f0-9]{64}$/.test(bound.fingerprint)||(bound.mode!=='talaworks_managed'&&bound.mode!=='byos')||bound.store.destinationId!==bound.destinationId)return fail();
 let used=false;
 return async(original:ReturnType<typeof parseWorkflowReservationRequest>,rawReceipt:unknown,rawClaim:unknown,signal:AbortSignal):Promise<{status:'stored';capacityReleased:false}>=>{
  if(used)return fail();used=true;
  try{
   const e=parseWorkflowReservationRequest(original),r=parseWorkflowReservationReceipt(rawReceipt,e);
   if(!hasWorkflowAttachmentRevisionHeadroom(e.scope))return fail();
   const c=parseWorkflowTransferClaim(rawClaim,e,r),claim=Object.freeze({...c,scope:Object.freeze(c.scope)});
   const live=()=>{const t=now();if(signal.aborted||!Number.isFinite(t)||t>=r.expiresAt||bound.store.destinationId!==claim.destinationId)return fail();};
   if(claim.destinationId!==bound.destinationId||claim.mode!==bound.mode||claim.fingerprint!==bound.fingerprint)return fail();
   async function check(){live();const p=obj(await repo.settledClaim(claim),'claim,writeState');live();if(p.writeState!=='settled_unknown'||JSON.stringify(parseWorkflowTransferClaim(p.claim,e,r))!==JSON.stringify(claim))return fail();}
   await check();
   const p=obj(await bound.store.discover(claim,signal),'generation,objectId,state');live();
   if(p.state!=='unique_verified_generation'||p.objectId!==claim.objectId||typeof p.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(p.generation))return fail();
   const ref=Object.freeze({objectId:claim.objectId,generation:p.generation});
   await verifyStagedObject({objectId:claim.objectId,expectedBytes:claim.bytes,expectedSha256:claim.sha256,expectedMime:claim.mime,allowedMimeTypes:[claim.mime],expiresAt:claim.expiresAt},bound.store.reader(ref),now,signal);
   await check();live();
   const expected:WorkflowStoredTarget={...claim,generation:ref.generation,state:'stored'};
   const marked=parseWorkflowStoredTarget(await repo.recordRecoveredGeneration(claim,ref),e,r);live();
   if(JSON.stringify(marked)!==JSON.stringify(parseWorkflowStoredTarget(expected,e,r)))return fail();
   // Separately invoked authorized stored readback and commit remain required.
   return {status:'stored',capacityReleased:false};
  }catch{return fail();}
 };
}
