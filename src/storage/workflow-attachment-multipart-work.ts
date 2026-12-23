// Closed work projection and final publication preparation. No signed or
// provider write adapter yet. Only trusted private ports can supply work.
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import {parsePartIntent} from './multipart-contract.ts';
import {parseWorkflowMultipartProgress,planWorkflowMultipart} from './workflow-attachment-multipart-contract.ts';
import {parseWorkflowStoredTarget,parseWorkflowTransferRequest,parseWorkflowPublicationReceipt,sameWorkflowAttachmentScope,type WorkflowTransferRequest} from './workflow-attachment-contract.ts';
import {createWorkflowPublicationPreparation} from './workflow-attachment-publication.ts';
import {storageId} from './user-storage-repository-scope.ts';
import {isAttachmentMime} from './attachment-formats.ts';
const fail=():never=>{throw Error('WORKFLOW_MULTIPART_WORK_UNAVAILABLE');};
const opaque=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export function parseWorkflowMultipartWork(raw:unknown,q:WorkflowTransferRequest,actor:VerifiedActor,manifest:readonly RuntimeDestination[]){
 const w=exact(raw,'claim,dispatchable,generation,intents,progress,providerId,unresolvedSequence');
 const c=exact(w.claim,'actorId,attemptId,bytes,destinationId,expiresAt,fingerprint,mime,mode,objectId,request,sessionId,sha256');
 const request=parseWorkflowTransferRequest(c.request);
 if(request.reservationId!==q.reservationId||!sameWorkflowAttachmentScope(request.scope,q.scope)||!storageId(c.attemptId)||c.actorId!==actor.principalId||c.sessionId!==actor.sessionId||
 !storageId(c.objectId)||!storageId(c.destinationId)||typeof c.bytes!=='number'||!isAttachmentMime(c.mime)||typeof c.sha256!=='string'||!/^[a-f0-9]{64}$/.test(c.sha256)||
 typeof c.expiresAt!=='number'||!Number.isSafeInteger(c.expiresAt)||c.expiresAt<=Date.now()||
 !manifest.some(d=>d.destinationId===c.destinationId&&d.mode===c.mode&&d.fingerprint===c.fingerprint))return fail();
 const progress=parseWorkflowMultipartProgress(w.progress,c.attemptId,c.bytes),g=planWorkflowMultipart(c.bytes);
 if(!Array.isArray(w.intents)||w.intents.length!==progress.confirmedParts||typeof w.dispatchable!=='boolean'||
 !(w.providerId===null||opaque(w.providerId))||!(w.generation===null||opaque(w.generation)))return fail();
 const intents=Object.freeze(w.intents.map((v,i)=>{const p=parsePartIntent(v,g);if(p.partNumber!==i+1)return fail();return Object.freeze(p);}));
 const pending=w.unresolvedSequence;
 if(!(pending===null||typeof pending==='number'&&Number.isInteger(pending)&&pending>=1&&pending<=4))return fail();
 if(progress.state==='start_pending'){
  if(w.providerId!==null||w.generation!==null||progress.confirmedParts!==0||!(pending===null||pending===1))return fail();
 }else if(progress.state==='uploading'){
  if(!opaque(w.providerId)||w.generation!==null||!(pending===null||pending===progress.confirmedParts+2&&pending<=3))return fail();
 }else{
  if(!opaque(w.providerId)||progress.confirmedParts!==2||!(pending===4&&w.generation===null||pending===null&&w.generation===w.providerId))return fail();
 }
 if(progress.pendingPart!==(pending===2||pending===3?pending-1:null)||w.dispatchable!==(pending===null&&w.generation===null))return fail();
 return Object.freeze({claim:Object.freeze({...c,request,mode:c.mode,fingerprint:c.fingerprint,attemptId:c.attemptId,objectId:c.objectId,destinationId:c.destinationId,bytes:c.bytes,mime:c.mime,sha256:c.sha256,expiresAt:c.expiresAt}),
 progress,intents,providerId:w.providerId,generation:w.generation,unresolvedSequence:pending,dispatchable:w.dispatchable});
}
export function createWorkflowMultipartPublication(input:Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;manifest:readonly RuntimeDestination[];signal:AbortSignal;
 work:(request:WorkflowTransferRequest,sessionId:string,signal:AbortSignal)=>Promise<unknown>;
 storedTarget:(request:WorkflowTransferRequest,sessionId:string,signal:AbortSignal)=>Promise<unknown>;
 publish:(request:WorkflowTransferRequest,sessionId:string,generation:string,bytes:number,sha256:string,mime:string,signal:AbortSignal)=>Promise<unknown>;
 resolveReader:(destinationId:string)=>Pick<PrivateObjectStore,'destinationId'|'reader'>|undefined;
}>){
 let used=false;
 const actor=Object.freeze({...input.actor}),manifest=Object.freeze(input.manifest.map(d=>Object.freeze({...d}))),signal=input.signal;
 async function live(){const a=await input.verify();if(signal.aborted||a.principalId!==actor.principalId||a.sessionId!==actor.sessionId)return fail();}
 return async(raw:unknown,sessionId:string)=>{
  if(used||!storageId(sessionId)||signal.aborted)return fail();used=true;
  const q=parseWorkflowTransferRequest(raw);await live();
  const w=parseWorkflowMultipartWork(await input.work(q,sessionId,signal),q,actor,manifest),c=w.claim;
  if(c.attemptId!==sessionId||!opaque(w.generation)||w.dispatchable||w.unresolvedSequence!==null)return fail();
  const prepare=createWorkflowPublicationPreparation({actor,verify:input.verify,manifest,signal,resolveReader:input.resolveReader,
   storedTarget:async(request)=>{
    const t=parseWorkflowStoredTarget(await input.storedTarget(request,sessionId,signal),q,actor,manifest);
    if(t.attemptId!==sessionId||t.generation!==w.generation||t.objectId!==c.objectId||t.destinationId!==c.destinationId||
     t.mode!==c.mode||t.fingerprint!==c.fingerprint||t.bytes!==c.bytes||t.mime!==c.mime||t.sha256!==c.sha256||t.expiresAt!==c.expiresAt)return fail();
    return t;
   }});
  const evidence=await prepare(q);await live();
  const result=await input.publish(q,sessionId,evidence.target.generation,evidence.bytes,evidence.sha256,evidence.mime,signal);
  await live();return parseWorkflowPublicationReceipt(result,evidence.target);
 };
}
