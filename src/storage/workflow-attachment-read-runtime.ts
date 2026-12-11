// Inactive request-owned composition with injected authorized read ports.
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import {createStorageRepositoryScope,storageId} from './user-storage-repository-scope.ts';
import {parseWorkflowAttachmentReadScope,parseWorkflowAttachmentPage,parseWorkflowAttachmentDownloadTarget,type WorkflowAttachmentReadScope} from './workflow-attachment-read-contract.ts';
import {verifiedStorageDownload} from '../workers/verified-storage-download.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_READ_UNAVAILABLE');};
type Reader=Pick<PrivateObjectStore,'destinationId'|'reader'>;
type Config=Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;signal:AbortSignal;manifest:readonly RuntimeDestination[];
 request:unknown;page:(scope:WorkflowAttachmentReadScope,after:string|null,limit:number,signal:AbortSignal)=>Promise<unknown>;
 target:(scope:WorkflowAttachmentReadScope,attachmentId:string,signal:AbortSignal)=>Promise<unknown>;
 resolveReader:(destination:Readonly<RuntimeDestination>)=>Reader|undefined;
}>;
export function createWorkflowAttachmentReadRuntime(config:Config){
 const {verify,signal,page,target,resolveReader}=config;
 const actor=Object.freeze({...config.actor}),manifest=Object.freeze(config.manifest.map(d=>Object.freeze({...d})));
 const context=createStorageRepositoryScope(verify,manifest,actor,signal),scope=parseWorkflowAttachmentReadScope(config.request);
 if(typeof page!=='function'||typeof target!=='function'||typeof resolveReader!=='function')return fail();
 let used=false;
 function once<T>(work:()=>Promise<T>){return context.run(async()=>{if(used||signal.aborted)return fail();used=true;await context.argumentsFor();return work();});}
 return Object.freeze({
  page:(after:string|null,limit:number)=>once(async()=>{
   if(!(after===null||storageId(after))||!Number.isSafeInteger(limit)||limit<1||limit>50)return fail();
   const result=parseWorkflowAttachmentPage(await page(scope,after,limit,signal),scope,after,limit);
   await context.argumentsFor();return result;
  }),
  download:(attachmentId:string)=>once(async()=>{
   if(!storageId(attachmentId))return fail();
   let binding:Readonly<RuntimeDestination>|undefined;
   return verifiedStorageDownload(async()=>{
    await context.argumentsFor();
    const result=parseWorkflowAttachmentDownloadTarget(await target(scope,attachmentId,signal),scope,attachmentId,manifest);
    const selected=manifest.find(d=>d.destinationId===result.destinationId&&d.mode===result.mode&&d.fingerprint===result.fingerprint);
    if(!selected||binding&&binding!==selected)return fail();
    binding=selected;
    await context.argumentsFor();
    // Keep exact scope/binding in the repeated target equality comparison.
    return result;
   },id=>binding?.destinationId===id?resolveReader(binding):undefined,signal);
  })
 });
}
