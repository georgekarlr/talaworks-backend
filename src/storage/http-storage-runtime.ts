// Server-only, unregistered HTTP runtime candidate. No SQL pool or filesystem
// configuration; no cleanup credential or client may enter this factory.
import {buildDestinationManifest,parseScopedByosKeyConfig,byosTransferAdapterConfig,type ByosTransferConfig} from './destination-manifest.ts';
import {createHostedMachineTokenProvider, type HostedMachineConfig} from './hosted-machine-token-provider.ts';
import {createAttachmentMachineClient} from './attachment-http-identity.ts';
import {createB2PrivateStore} from './b2-private-store.ts';
import {createB2MultipartStore} from './b2-multipart-store.ts';
import {createHttpTransferRepository} from './http-transfer-repository.ts';
import {createHttpFileLifecycle} from './http-file-lifecycle-repository.ts';
import {createHttpOutputTransferRepository} from './http-output-transfer-repository.ts';
import {createHttpStaffOutputPageRepository} from './http-staff-output-page-repository.ts';
import {createHttpReleasedOutputRepository} from './http-released-output-repository.ts';
import {bindHttpMultipart,createHttpMultipartRepository,createHttpStaffMultipartRepository} from './http-multipart-repository.ts';
import {createHttpMultipartCommit,createHttpStaffMultipartCommit} from './http-multipart-commit.ts';
import {createMultipartOrchestrator} from './multipart-orchestrator.ts';
import {transferAttachment,transferOwnedAttachment,type OwnedTransferInput} from './attachment-transfer.ts';
import {readCommittedAttachment} from './attachment-download.ts';
import type {VerifiedActor,ReserveInput} from './transfer-repository.ts';
import type {FileLifecycleCall} from './file-lifecycle-repository.ts';
import type {StaffPageRequest} from '../http/staff-output-page.ts';
import type {OutputCommand} from './output-management-repository.ts';
type Verify=()=>Promise<VerifiedActor>;
type TransferInput={reservationId:string;expectedRevision:number;bytes:Uint8Array};
export type HttpStorageReview={
 enabled?:boolean;reviewed?:boolean;fileLifecycle?:boolean;staffPages?:boolean;staffTransfers?:boolean;releasedPages?:boolean;releasedDownloads?:boolean;multipart?:boolean;staffMultipart?:boolean;
};
export type HttpStorageRuntimeConfig={review:HttpStorageReview;machine?:HostedMachineConfig;managed?:readonly ByosTransferConfig[];byos?:readonly ByosTransferConfig[]};
const fail=():never=>{throw Error('HTTP_STORAGE_RUNTIME_UNAVAILABLE');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const keys=['enabled','reviewed','fileLifecycle','staffPages','staffTransfers','releasedPages','releasedDownloads','multipart','staffMultipart'] as const;
export function createHttpStorageRuntime(config:HttpStorageRuntimeConfig,http:typeof fetch=fetch){
 const raw=config?.review;
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).some(k=>!keys.includes(k as typeof keys[number]))||Object.values(raw).some(v=>typeof v!=='boolean'))return fail();
 const review=Object.freeze({...raw});
 if(review.enabled!==true){
  if(keys.slice(2).some(k=>review[k]===true))return fail();
  return null;
 }
 if(review.reviewed!==true||review.fileLifecycle!==true||review.staffTransfers&&!review.staffPages||review.releasedDownloads&&!review.releasedPages||review.staffMultipart&&(!review.multipart||!review.staffTransfers))return fail();
 if(!config.machine||config.machine.purpose!=='transfer')return fail();
 const machine=Object.freeze({...config.machine});
 // Validate the machine config without network access or retained token state.
 createHostedMachineTokenProvider(machine,http);
 if(!Array.isArray(config.managed??[])||!Array.isArray(config.byos??[])||(config.managed?.length??0)+(config.byos?.length??0)>32)return fail();
 const managed=(config.managed??[]).map(parseScopedByosKeyConfig),byos=(config.byos??[]).map(parseScopedByosKeyConfig);
 const manifest=Object.freeze(buildDestinationManifest(managed,byos).map(b=>Object.freeze(b)));
 const configs=[...managed,...byos].map(byosTransferAdapterConfig);
 const stores=new Map(configs.map(c=>[c.destinationId,createB2PrivateStore(c,http)]));
 const uploads=review.multipart?new Map(configs.map(c=>[c.destinationId,createB2MultipartStore(c,http)])):undefined;
 const resolve=(destinationId:string)=>stores.get(destinationId);
 const bindings=manifest.map(b=>{const store=resolve(b.destinationId);if(!store)return fail();return {...b,store};});
 // Local composition capabilities only, NOT hosted readiness or public API
 // capabilities. Never publish these flags until consolidated acceptance.
 const capabilities=Object.freeze({fileLifecycle:true,attachmentTransfer:true,attachmentDownload:true,staffOutputPages:review.staffPages===true,staffOutputTransfers:review.staffTransfers===true,releasedOutputPages:review.releasedPages===true,approvalOutputDownloads:review.releasedDownloads===true,attachmentMultipart:review.multipart===true,staffMultipart:review.staffMultipart===true});
 function forRequest(verify:Verify){
  if(typeof verify!=='function')return fail();
  const client=createAttachmentMachineClient(machine,createHostedMachineTokenProvider(machine,http),http);
  let actor:VerifiedActor|undefined,active=false;
  const bound=async()=>{
   const a=await verify();
   if(!id(a?.principalId)||!id(a?.sessionId)||actor&&(actor.principalId!==a.principalId||actor.sessionId!==a.sessionId))return fail();
   actor={principalId:a.principalId,sessionId:a.sessionId};return {...actor};
  };
  // No concurrent binary work in one scope; outer HTTP admission and
  // deployment-wide limits remain a separate integration requirement.
  const run=async<T>(work:()=>Promise<T>)=>{if(active)return fail();active=true;try{return await work();}finally{active=false;}};
  const applicant=(submissionId:string)=>createHttpTransferRepository(client,bound,submissionId,manifest);
  const output=(submissionId:string,draftId:string)=>createHttpOutputTransferRepository(client,bound,submissionId,draftId,manifest);
  const staff=()=>createHttpStaffOutputPageRepository(client,bound,manifest);
  const released=(submissionId:string)=>createHttpReleasedOutputRepository(client,bound,submissionId,manifest);
  const lifecycle=createHttpFileLifecycle(client,manifest);
  function multipart(staffDomain:boolean){
   const context=bindHttpMultipart(bound,manifest);
   const repo=staffDomain?createHttpStaffMultipartRepository(client,context):createHttpMultipartRepository(client,context);
   const orchestrator=createMultipartOrchestrator(repo,id=>uploads?.get(id));
   const commit=staffDomain?createHttpStaffMultipartCommit(client,bound,bindings):createHttpMultipartCommit(client,bound,bindings);
   return Object.freeze({
    begin:(...args:Parameters<typeof orchestrator.begin>)=>run(()=>orchestrator.begin(...args)),
    status:(...args:Parameters<typeof orchestrator.status>)=>run(()=>orchestrator.status(...args)),
    uploadPart:(...args:Parameters<typeof orchestrator.uploadPart>)=>run(()=>orchestrator.uploadPart(...args)),
    uploadOwnedPart:(...args:Parameters<typeof orchestrator.uploadOwnedPart>)=>run(()=>orchestrator.uploadOwnedPart(...args)),
    finish:(...args:Parameters<typeof orchestrator.finish>)=>run(()=>orchestrator.finish(...args)),
    commit:(...args:Parameters<typeof commit>)=>run(()=>commit(...args))
   });
  }
  return Object.freeze({
   fileLifecycle:(call:FileLifecycleCall)=>run(()=>lifecycle(bound,call)),
   reserve:(submissionId:string,input:ReserveInput)=>run(()=>applicant(submissionId).reserve(input)),
   transfer:(submissionId:string,input:TransferInput,signal:AbortSignal)=>run(()=>transferAttachment(input,applicant(submissionId),resolve,signal)),
   transferOwned:(submissionId:string,input:OwnedTransferInput,signal:AbortSignal)=>run(()=>transferOwnedAttachment(input,applicant(submissionId),resolve,signal)),
   download:(submissionId:string,attachmentId:string,signal:AbortSignal)=>run(()=>{const repo=applicant(submissionId);return readCommittedAttachment(()=>repo.downloadTarget(attachmentId),resolve,signal);}),
   ...(capabilities.staffOutputPages?{
    staffOutputPage:(request:StaffPageRequest)=>run(()=>staff().page(request)),
    staffOutputCommand:(submissionId:string,revision:number,command:OutputCommand)=>run(()=>staff().command(submissionId,revision,command))
   }:{}),
   ...(capabilities.staffOutputTransfers?{
    reserveOutput:(submissionId:string,draftId:string,input:ReserveInput)=>run(()=>output(submissionId,draftId).reserve(input)),
    transferOutput:(submissionId:string,draftId:string,input:TransferInput,signal:AbortSignal)=>run(()=>transferAttachment(input,output(submissionId,draftId),resolve,signal)),
    transferOwnedOutput:(submissionId:string,draftId:string,input:OwnedTransferInput,signal:AbortSignal)=>run(()=>transferOwnedAttachment(input,output(submissionId,draftId),resolve,signal))
   }:{}),
   ...(capabilities.releasedOutputPages?{outputPage:(submissionId:string,after:string|null,limit:number)=>run(()=>released(submissionId).page(after,limit))}:{}),
   ...(capabilities.approvalOutputDownloads?{outputDownload:(submissionId:string,attachmentId:string,signal:AbortSignal)=>run(()=>released(submissionId).read(attachmentId,resolve,signal))}:{}),
   ...(capabilities.attachmentMultipart?{multipart:multipart(false)}:{}),
   ...(capabilities.staffMultipart?{staffMultipart:multipart(true)}:{})
  });
 }
 return Object.freeze({capabilities,forRequest});
}
