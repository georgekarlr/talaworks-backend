// Closed metadata/read operations. Provider credentials and raw targets
// stay in trusted server composition. No provider mutation from this module.
import {parseWorkflowDetach,parseWorkflowDetachReceipt} from './workflow-attachment-retirement-contract.ts';
import {parseWorkflowCancellationInput,parseWorkflowCancellationReceipt,parseWorkflowReservationPage} from './workflow-attachment-cancellation-contract.ts';
import {parseWorkflowAttachmentScope} from './workflow-attachment-contract.ts';
import {storageId} from './user-storage-repository-scope.ts';
import {parseWorkflowReservationInput,parseWorkflowReservationReceipt,parseWorkflowTransferRequest} from './workflow-attachment-contract.ts';
import {parseWorkflowAttachmentReadScope,parseWorkflowAttachmentPage,parseWorkflowAttachmentDownloadTarget} from './workflow-attachment-read-contract.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {createB2PrivateStore} from './b2-private-store.ts';
import {parseScopedByosKeyConfig,destinationFingerprint,byosTransferAdapterConfig,type ByosTransferConfig,type RuntimeDestination} from './destination-manifest.ts';
import {verifiedStorageDownload} from '../workers/verified-storage-download.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {createWorkflowProofSigner,WorkflowSignedCall,WorkflowSignedOperation} from './workflow-attachment-signed-contract.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_ENDPOINT_UNAVAILABLE');};
type Config=Readonly<{actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;signal:AbortSignal;
 sign:ReturnType<typeof createWorkflowProofSigner>;transport:(call:WorkflowSignedCall,signal:AbortSignal)=>Promise<unknown>;
 managed:readonly ByosTransferConfig[];byos:readonly ByosTransferConfig[];providerHttp:typeof fetch}>;
export function createWorkflowAttachmentEndpoints(config:Config){
 const {actor,verify,signal,sign,transport,providerHttp}=config;
 let used=false;
 async function recheck(){const a=await verify();if(signal.aborted||a.principalId!==actor.principalId||a.sessionId!==actor.sessionId)return fail();}
 async function call(op:WorkflowSignedOperation,payload:unknown){await recheck();const proof=await sign(op,actor,payload);if(signal.aborted||proof.operation!=='workflow.'+op)return fail();const raw=await transport(proof,signal);await recheck();return raw;}
 async function once<T>(fn:()=>Promise<T>){if(used||signal.aborted)return fail();used=true;return fn();}
 return Object.freeze({
  detach:(raw:unknown)=>once(async()=>{const q=parseWorkflowDetach(raw);return parseWorkflowDetachReceipt(await call('detach',{p_request:q}),q);}),
  cancel:(raw:unknown)=>once(async()=>{const q=parseWorkflowCancellationInput(raw);return parseWorkflowCancellationReceipt(await call('cancel',{p_request:q}),q);}),
  reservationPage:(raw:unknown,after:string|null,limit:number)=>once(async()=>{const q=parseWorkflowAttachmentScope(raw);return parseWorkflowReservationPage(await call('reservationPage',{p_request:q,p_after:after,p_limit:limit}),q,after,limit);}),
  reserve:(raw:unknown)=>once(async()=>{const q=parseWorkflowReservationInput(raw);return parseWorkflowReservationReceipt(await call('reserve',{p_request:q}),q);}),
  receipt:(raw:unknown)=>once(async()=>{
   const q=parseWorkflowTransferRequest(raw),v=await call('receiptLookup',{p_request:q});
   // Exact server-derived reservation metadata, never supplied by browser.
   if(!v||typeof v!=='object'||Array.isArray(v))return fail();
   const p=v as Record<string,unknown>;
   if(typeof p.bytes!=='number'||!Number.isSafeInteger(p.bytes)||p.bytes<1||p.bytes>10485760||!isAttachmentMime(p.mime))return fail();
   if(Object.keys(p).sort().join(',')!=='attachmentId,bytes,fieldId,mime,reservationId,state,stepRevision,submissionId,submissionRevision,visitRevision'||
    !storageId(p.attachmentId)||p.reservationId!==q.reservationId||p.fieldId!==q.scope.fieldId||p.submissionId!==q.scope.submissionId||
    p.visitRevision!==q.scope.visitRevision+1||p.stepRevision!==q.scope.stepRevision||p.submissionRevision!==q.scope.submissionRevision+1||p.state!=='committed')return fail();
   return Object.freeze({...p});
  }),
  page:(raw:unknown,after:string|null,limit:number)=>once(async()=>{
   const q=parseWorkflowAttachmentReadScope(raw);
   return parseWorkflowAttachmentPage(await call('page',{p_request:q,p_after:after,p_limit:limit}),q,after,limit);
  }),
  download:(raw:unknown,attachmentId:string)=>once(async()=>{
   const q=parseWorkflowAttachmentReadScope(raw);
   if(!storageId(attachmentId)||config.managed.length+config.byos.length>1024)return fail();
   const manifest:RuntimeDestination[]=[],index=new Map<string,ByosTransferConfig>();
   for(const mode of ['talaworks_managed','byos'] as const)for(const input of mode==='byos'?config.byos:config.managed){
    const d=parseScopedByosKeyConfig(input);if(index.has(d.destinationId))return fail();index.set(d.destinationId,d);
    manifest.push({destinationId:d.destinationId,mode,fingerprint:destinationFingerprint(mode,d)});
   }
   let pinned:ReturnType<typeof parseWorkflowAttachmentDownloadTarget>|undefined;
   return verifiedStorageDownload(async()=>{
    const target=parseWorkflowAttachmentDownloadTarget(await call('downloadTarget',{p_request:q,p_attachment:attachmentId}),q,attachmentId,manifest);
    if(pinned&&JSON.stringify(pinned)!==JSON.stringify(target))return fail();
    pinned=target;return target;
   },id=>{
    const d=index.get(id),target=pinned;
    if(!d||!target||target.destinationId!==id)return undefined;
    // Outer admitted download lane denies uploads; only the exact verified
    // reader is exposed, even though existing transfer key can write.
    const store=createB2PrivateStore(byosTransferAdapterConfig(d),providerHttp);
    return {destinationId:id,reader:ref=>{if(ref.objectId!==target.objectId||ref.generation!==target.generation)return fail();return store.reader(ref);}};
   },signal);
  })
 });
}
