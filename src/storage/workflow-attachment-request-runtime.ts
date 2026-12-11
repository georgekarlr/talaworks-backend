// Inactive request-owned signed transaction composition. No actual transport,
// upload or route. The trusted observation source and private transport must
// be supplied by a future reviewed composition; not by browser data.
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import {createStorageRepositoryScope,storageId} from './user-storage-repository-scope.ts';
import {parseWorkflowTransferRequest,parseWorkflowPublicationReceipt,sameWorkflowAttachmentScope} from './workflow-attachment-contract.ts';
import {parseWorkflowClaim,parseWorkflowDispatchIntent,parseWorkflowObservation,parseWorkflowStoredObservation,type WorkflowClaim,type WorkflowDispatchIntent,type WorkflowObservation} from './workflow-attachment-transaction-contract.ts';
import {createWorkflowPublicationPreparation} from './workflow-attachment-publication.ts';
import {createWorkflowProofSigner,type WorkflowSignedCall,type WorkflowSignedOperation} from './workflow-attachment-signed-contract.ts';
const fail=():never=>{throw Error('WORKFLOW_TRANSACTION_UNCONFIRMED');};
type Reader=Pick<PrivateObjectStore,'destinationId'|'reader'>;
type Config=Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;manifest:readonly RuntimeDestination[];
 destinationId:string;request:unknown;signal:AbortSignal;
 sign:ReturnType<typeof createWorkflowProofSigner>;
 transport:(call:WorkflowSignedCall,signal:AbortSignal)=>Promise<unknown>;
 resolveReader:(destinationId:string)=>Reader|undefined;
}>;
export function createWorkflowAttachmentRequestRuntime(config:Config){
 const {signal,verify,sign,transport,resolveReader}=config;
 if(typeof sign!=='function'||typeof transport!=='function'||typeof resolveReader!=='function')return fail();
 const actor=Object.freeze({...config.actor});
 const manifest=Object.freeze(config.manifest.map(m=>Object.freeze({...m})));
 const scope=createStorageRepositoryScope(verify,manifest,actor,signal);
 const dest=manifest.find(m=>m.destinationId===config.destinationId);
 if(!dest)return fail();
 const request=parseWorkflowTransferRequest(config.request);
 const common=Object.freeze({p_request:request,p_destination:dest.destinationId,p_mode:dest.mode,p_fingerprint:dest.fingerprint});
 let stage:'new'|'claimed'|'spent'|'observed'|'done'|'failed'='new';
 let claim:WorkflowClaim|undefined,intent:WorkflowDispatchIntent|undefined,observation:WorkflowObservation|undefined;
 async function call(op:WorkflowSignedOperation,fields:Record<string,unknown>={}){
  await scope.argumentsFor();
  const proof=await sign(op,actor,{...common,...fields});
  if(signal.aborted||proof.operation!=='workflow.'+op)return fail();
  const raw=await transport(proof,signal);
  await scope.argumentsFor();
  if(signal.aborted)return fail();
  return raw;
 }
 function run<T>(expected:typeof stage,next:typeof stage,work:()=>Promise<T>){
  return scope.run(async()=>{
   if(stage!==expected||signal.aborted)return fail();
   // Failure poisons this request; no automatic replay or second dispatch.
   stage='failed';
   const result=await work();
   if(signal.aborted)return fail();
   stage=next;return result;
  });
 }
 function currentClaim(){if(!claim||claim.expiresAt<=Date.now())return fail();return claim;}
 return Object.freeze({
  claim:()=>run('new','claimed',async()=>{
   claim=parseWorkflowClaim(await call('claim'),request,actor,[dest]);return claim;
  }),
  spend:(raw:unknown)=>run('claimed','spent',async()=>{
   const c=currentClaim();intent=parseWorkflowDispatchIntent(raw,c);
   if(await call('spend',{p_attempt:c.attemptId,p_operation:intent.operationId,p_intent:intent.intentDigest})!==true)return fail();
   return intent;
  }),
  // Only a trusted future provider adapter may supply positive evidence.
  observe:(raw:unknown)=>run('spent','observed',async()=>{
   const c=currentClaim();if(!intent)return fail();
   observation=parseWorkflowObservation(raw,c,intent);
   if(await call('observe',{p_attempt:c.attemptId,p_operation:observation.operationId,p_intent:observation.intentDigest,p_generation:observation.generation,p_result:observation.resultDigest})!==true)return fail();
   return observation;
  }),
  publish:()=>run('observed','done',async()=>{
   const c=currentClaim(),o=observation;if(!o)return fail();
   const prepare=createWorkflowPublicationPreparation({actor,verify,manifest:[dest],signal,
    storedTarget:async(q)=>{
     if(q.reservationId!==request.reservationId||!sameWorkflowAttachmentScope(q.scope,request.scope))return fail();
     return parseWorkflowStoredObservation(await call('storedTarget',{p_attempt:c.attemptId}),c,o,actor,[dest]);
    },resolveReader});
   const e=await prepare(request);
   return parseWorkflowPublicationReceipt(await call('publish',{p_attempt:c.attemptId,p_generation:e.target.generation,p_bytes:e.bytes,p_sha256:e.sha256,p_mime:e.mime}),e.target);
  }),
  // Separate receipt-only request, not a retry of a mutation. The server
  // must obtain the attempt ID and reservation expectations from trusted
  // metadata. Raw provider targets are never returned by this method.
  receipt:(attemptId:string,expected:Readonly<{bytes:number;mime:string}>)=>run('new','done',async()=>{
   if(!storageId(attemptId))return fail();
   const bytes=expected.bytes,mime=expected.mime;
   const raw=await call('receipt',{p_attempt:attemptId});
   if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
   const v=raw as Record<string,unknown>,s=request.scope;
   if(Object.keys(v).sort().join(',')!=='attachmentId,bytes,fieldId,mime,reservationId,state,stepRevision,submissionId,submissionRevision,visitRevision'||
    !storageId(v.attachmentId)||v.reservationId!==request.reservationId||v.submissionId!==s.submissionId||v.fieldId!==s.fieldId||
    v.visitRevision!==s.visitRevision+1||v.stepRevision!==s.stepRevision||v.submissionRevision!==s.submissionRevision+1||
    v.bytes!==bytes||v.mime!==mime||v.state!=='committed')return fail();
   return Object.freeze({...v});
  })
 });
}
