// Canonical v2 serving candidate. No SQL pool or filesystem
// configuration; no cleanup credential or client may enter this factory.
import {buildDestinationManifest,parseScopedByosKeyConfig,managedTransferConfig,byosTransferAdapterConfig,type ByosTransferConfig} from './destination-manifest.ts';
import {createHostedMachineTokenProvider, type HostedMachineConfig} from './hosted-machine-token-provider.ts';
import {createAttachmentMachineClient} from './attachment-http-identity.ts';
import {createCanonicalMachineRpc} from './canonical-machine-rpc.ts';
import {createUserStoragePorts,type UserStorageRequestConfig,type CanonicalStoragePorts} from './user-storage-rpc.ts';
import {createB2PrivateStore} from './b2-private-store.ts';
import {createHttpTransferRepository} from './http-transfer-repository.ts';
import {createHttpFileLifecycle} from './http-file-lifecycle-repository.ts';
import {createHttpOutputTransferRepository} from './http-output-transfer-repository.ts';
import {createHttpStaffOutputPageRepository} from './http-staff-output-page-repository.ts';
import {createHttpReleasedOutputRepository} from './http-released-output-repository.ts';
import {consumeOwnedTransferBody,type OwnedTransferInput} from './attachment-transfer.ts';
import {consumeOwnedMultipartBody,type OwnedMultipartBody,type PartGeometry,type MultipartScope} from './multipart-orchestrator.ts';
import {createCanonicalSingleTransfer} from './canonical-single-transfer.ts';
import {createCanonicalMultipartTransfer} from './canonical-multipart-transfer.ts';
import {createHash} from 'node:crypto';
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
export type CanonicalStorageRuntimeConfig=HttpStorageRuntimeConfig&{intentKey:Uint8Array};
type SharedRuntimeConfig=Omit<CanonicalStorageRuntimeConfig,'machine'>;
// Historical candidate retains its original signature. Both paths reuse the
// same storage orchestration; new user composition does not instantiate it.
export function createCanonicalStorageRuntime(config:CanonicalStorageRuntimeConfig,machineHttp:typeof fetch,providerHttp:typeof fetch){
 return createCanonicalStorageRuntimeWithPorts(config,()=>{
  if(!config.machine||config.machine.purpose!=='transfer'||typeof machineHttp!=='function')return fail();
  const machine=Object.freeze({...config.machine});
  const legacy=createAttachmentMachineClient(machine,createHostedMachineTokenProvider(machine,machineHttp),machineHttp);
  const client=Object.freeze({
   transfer:(op:Parameters<typeof legacy.transfer>[0],args:Parameters<typeof legacy.transfer>[1])=>op==='reserve'||op==='downloadTarget'?legacy.transfer(op,args):Promise.reject(Error('LEGACY_MUTATION_DENIED')),
   outputTransfer:(op:Parameters<typeof legacy.outputTransfer>[0],args:Parameters<typeof legacy.outputTransfer>[1])=>op==='reserve'?legacy.outputTransfer(op,args):Promise.reject(Error('LEGACY_MUTATION_DENIED')),
   lifecycle:legacy.lifecycle,staffOutput:legacy.staffOutput,releasedOutput:legacy.releasedOutput
  });
  return {client,rpc:createCanonicalMachineRpc(machine,createHostedMachineTokenProvider(machine,machineHttp),machineHttp)};
 },providerHttp);
}
export function createUserSessionStorageRuntime(config:SharedRuntimeConfig,request:UserStorageRequestConfig,rpcHttp:typeof fetch,providerHttp:typeof fetch){
 const actor=Object.freeze({...request.actor}),ports=createUserStoragePorts({...request,actor},rpcHttp);
 const runtime=createCanonicalStorageRuntimeWithPorts(config,()=>ports,providerHttp);
 if(!runtime)return null;
 return Object.freeze({...runtime,forRequest(verify:Verify){
  return runtime.forRequest(async()=>{const current=await verify();if(request.signal.aborted||current.principalId!==actor.principalId||current.sessionId!==actor.sessionId)return fail();return current;});
 }});
}
// Pure capability calculation, not production readiness or authorization.
export function canonicalStorageCapabilities(config:SharedRuntimeConfig){
 const raw=config?.review;
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).some(k=>!keys.includes(k as typeof keys[number]))||Object.values(raw).some(v=>typeof v!=='boolean'))return fail();
 const review=Object.freeze({...raw});
 if(review.enabled!==true){
  if(keys.slice(2).some(k=>review[k]===true))return fail();
  return null;
 }
 if(review.reviewed!==true||review.fileLifecycle!==true||review.staffTransfers&&!review.staffPages||review.releasedDownloads&&!review.releasedPages||review.staffMultipart&&(!review.multipart||!review.staffTransfers))return fail();
 const capabilities=Object.freeze({fileLifecycle:true,attachmentTransfer:true,attachmentDownload:true,staffOutputPages:review.staffPages===true,staffOutputTransfers:review.staffTransfers===true,releasedOutputPages:review.releasedPages===true,approvalOutputDownloads:review.releasedDownloads===true,attachmentMultipart:review.multipart===true,staffMultipart:review.staffMultipart===true});
 return capabilities;
}
function createCanonicalStorageRuntimeWithPorts(config:SharedRuntimeConfig,makePorts:()=>CanonicalStoragePorts,providerHttp:typeof fetch){
 if(!(config.intentKey instanceof Uint8Array)||config.intentKey.byteLength!==32||typeof makePorts!=='function'||typeof providerHttp!=='function')return fail();
 const intentKey=new Uint8Array(config.intentKey);
 const available=canonicalStorageCapabilities(config);
 if(!available)return null;
 const capabilities=available;
 if(!Array.isArray(config.managed??[])||!Array.isArray(config.byos??[])||(config.managed?.length??0)+(config.byos?.length??0)>32)return fail();
 const managed=(config.managed??[]).map(parseScopedByosKeyConfig),byos=(config.byos??[]).map(parseScopedByosKeyConfig);
 const manifest=Object.freeze(buildDestinationManifest(managed,byos).map(b=>Object.freeze(b)));
 const configs=[...managed.map(managedTransferConfig),...byos.map(byosTransferAdapterConfig)];
 // Read-side provider transport has no mutation or upload-URL path.
 const readHttp:typeof fetch=async(input,init)=>{
  if(typeof input!=='string'||init?.redirect!=='manual'||init.cache!=='no-store'||init.signal?.aborted)return fail();
  const u=new URL(input),method=init.method??'GET';
  if(u.protocol!=='https:'||u.port||u.username||u.password||u.hash)return fail();
  if(method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search&&!init.body)return providerHttp(input,init);
  if(method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_list_buckets'&&!u.search)return providerHttp(input,init);
  if(method==='GET'&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
   [...u.searchParams.keys()].join(',')==='fileId'&&!init.body)return providerHttp(input,init);
  return fail();
 };
 const stores=new Map(configs.map(c=>{
  const store=createB2PrivateStore(c,readHttp);
  return [c.destinationId,Object.freeze({destinationId:store.destinationId,reader:store.reader,put:async()=>fail()})] as const;
 }));
 const resolve=(destinationId:string)=>stores.get(destinationId);
 // Local composition capabilities only, NOT hosted readiness or public API
 // capabilities. Never publish these flags until consolidated acceptance.

 function forRequest(verify:Verify){
  if(typeof verify!=='function')return fail();
  const {client,rpc}=makePorts();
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
  const canonical={rpc,managed,byos,verifyActor:bound,intentKey,providerHttp};
  const single=createCanonicalSingleTransfer(canonical);
  async function upload(submissionId:string,draftId:string|null,input:TransferInput,signal:AbortSignal){
   return single.transfer({submissionId,draftId,reservationId:input.reservationId,
    revision:input.expectedRevision,caseRevision:draftId===null?input.expectedRevision:null,bytes:input.bytes},signal);
  }
  async function uploadOutput(submissionId:string,draftId:string,input:TransferInput,signal:AbortSignal){
   const result=await upload(submissionId,draftId,input,signal);
   if(!('draftId' in result)||result.draftId!==draftId)return fail();
   return Object.freeze({...result,draftId});
  }
  function multipart(staffDomain:boolean){
   const service=createCanonicalMultipartTransfer(canonical);
   function check(s:MultipartScope){if(!s||(s.draftId!==null)!==staffDomain)return fail();return s;}
   return Object.freeze({
    begin:(s:MultipartScope,signal:AbortSignal)=>run(()=>service.begin(check(s),signal)),
    status:(s:MultipartScope,sid:string,signal:AbortSignal)=>run(()=>service.status(check(s),sid,signal)),
    uploadPart:(s:MultipartScope,sid:string,intent:Parameters<typeof service.uploadPart>[2],bytes:Uint8Array,signal:AbortSignal)=>run(()=>service.uploadPart(check(s),sid,intent,bytes,signal)),
    uploadOwnedPart:(s:MultipartScope,sid:string,g:PartGeometry,handle:OwnedMultipartBody,signal:AbortSignal)=>run(()=>{
     const bytes=consumeOwnedMultipartBody(handle);
     if(!g||Object.keys(g).sort().join(',')!=='bytes,offset,partNumber'||g.bytes!==bytes.length)return fail();
     return service.uploadPart(check(s),sid,{...g,sha1:createHash('sha1').update(bytes).digest('hex'),sha256:createHash('sha256').update(bytes).digest('hex')},bytes,signal);
    }),
    finish:(s:MultipartScope,sid:string,signal:AbortSignal)=>run(()=>service.finish(check(s),sid,signal)),
    commit:(s:MultipartScope,sid:string,signal:AbortSignal)=>run(()=>service.commit(check(s),sid,signal))
   });
  }
  return Object.freeze({
   fileLifecycle:(call:FileLifecycleCall)=>run(()=>lifecycle(bound,call)),
   reserve:(submissionId:string,input:ReserveInput)=>run(()=>applicant(submissionId).reserve(input)),
   transfer:(submissionId:string,input:TransferInput,signal:AbortSignal)=>run(()=>upload(submissionId,null,input,signal)),
   transferOwned:(submissionId:string,input:OwnedTransferInput,signal:AbortSignal)=>run(()=>upload(submissionId,null,{reservationId:input.reservationId,expectedRevision:input.expectedRevision,bytes:consumeOwnedTransferBody(input.body)},signal)),
   download:(submissionId:string,attachmentId:string,signal:AbortSignal)=>run(()=>{const repo=applicant(submissionId);return readCommittedAttachment(()=>repo.downloadTarget(attachmentId),resolve,signal);}),
   ...(capabilities.staffOutputPages?{
    staffOutputPage:(request:StaffPageRequest)=>run(()=>staff().page(request)),
    staffOutputCommand:(submissionId:string,revision:number,command:OutputCommand)=>run(()=>staff().command(submissionId,revision,command))
   }:{}),
   ...(capabilities.staffOutputTransfers?{
    reserveOutput:(submissionId:string,draftId:string,input:ReserveInput)=>run(()=>output(submissionId,draftId).reserve(input)),
    transferOutput:(submissionId:string,draftId:string,input:TransferInput,signal:AbortSignal)=>run(()=>uploadOutput(submissionId,draftId,input,signal)),
    transferOwnedOutput:(submissionId:string,draftId:string,input:OwnedTransferInput,signal:AbortSignal)=>run(()=>uploadOutput(submissionId,draftId,{reservationId:input.reservationId,expectedRevision:input.expectedRevision,bytes:consumeOwnedTransferBody(input.body)},signal))
   }:{}),
   ...(capabilities.releasedOutputPages?{outputPage:(submissionId:string,after:string|null,limit:number)=>run(()=>released(submissionId).page(after,limit))}:{}),
   ...(capabilities.approvalOutputDownloads?{outputDownload:(submissionId:string,attachmentId:string,signal:AbortSignal)=>run(()=>released(submissionId).read(attachmentId,resolve,signal))}:{}),
   ...(capabilities.attachmentMultipart?{multipart:multipart(false)}:{}),
   ...(capabilities.staffMultipart?{staffMultipart:multipart(true)}:{})
  });
 }
 return Object.freeze({capabilities,forRequest});
}
