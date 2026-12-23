// Unregistered server-only cleanup composition. Never import into browser or
// public request routing. No SQL pool, sweep, scheduler or implicit retry.
import {parseScopedByosKeyConfig,byosTransferAdapterConfig,destinationFingerprint,type DestinationMode,type ByosTransferConfig} from './destination-manifest.ts';
import {createHostedAttachmentMachineClient,createHostedMachineTokenProvider,type HostedMachineConfig} from './hosted-machine-token-provider.ts';
import {createB2RemovalStore} from './b2-private-store.ts';
import {createB2MultipartCleanupStore} from './b2-multipart-cleanup-store.ts';
import {createHttpCleanupRepository} from './http-cleanup-repository.ts';
import {createHttpMultipartCleanupRepository,createHttpMultipartRecoveryRepository} from './http-multipart-cleanup-repository.ts';
import {reconcileAttachmentRemoval} from './attachment-cleanup.ts';
import {createMultipartCleanupCoordinator} from './multipart-cleanup-coordinator.ts';
import type {CleanupBinding} from './byos-cleanup-config.ts';
export type HttpCleanupReview={enabled?:boolean;reviewed?:boolean;applicant?:boolean;output?:boolean;multipart?:boolean};
export type HttpCleanupRuntimeConfig={
 review:HttpCleanupReview;machine?:HostedMachineConfig;mode?:DestinationMode;
 single?:ByosTransferConfig;multipart?:ByosTransferConfig;
 // Reviewed nonsecret inventory only. Actual deployed identity and key
 // separation must also be checked by the operator before activation.
 transferInventory?:{subject:string;keyIds:readonly string[]};
};
const fail=():never=>{throw Error('HTTP_CLEANUP_RUNTIME_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const keys=['enabled','reviewed','applicant','output','multipart'] as const;
export function createHttpCleanupRuntime(config:HttpCleanupRuntimeConfig,http:typeof fetch=fetch){
 const raw=config?.review;
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).some(k=>!keys.includes(k as typeof keys[number]))||Object.values(raw).some(v=>typeof v!=='boolean'))return fail();
 const review=Object.freeze({...raw});
 if(review.enabled!==true){
  if(keys.slice(2).some(k=>review[k]===true))return fail();
  return null;
 }
 if(review.reviewed!==true||!keys.slice(2).some(k=>review[k]===true)||!config.machine||config.machine.purpose!=='cleanup'||!['byos','talaworks_managed'].includes(String(config.mode)))return fail();
 const mode=config.mode!,machine=Object.freeze({...config.machine}),inventory=config.transferInventory;
 if(!inventory||!id(inventory.subject)||machine.subject===inventory.subject||!Array.isArray(inventory.keyIds)||inventory.keyIds.length>32||inventory.keyIds.some(k=>!opaque(k))||new Set(inventory.keyIds).size!==inventory.keyIds.length)return fail();
 const excluded=new Set(inventory.keyIds);
 createHostedMachineTokenProvider(machine,http); // validate without I/O
 const singleEnabled=review.applicant===true||review.output===true;
 if(singleEnabled!==Boolean(config.single)||(review.multipart===true)!==Boolean(config.multipart))return fail();
 const single=singleEnabled?parseScopedByosKeyConfig(config.single):undefined;
 const multipart=review.multipart===true?parseScopedByosKeyConfig(config.multipart):undefined;
 for(const c of [single,multipart])if(c&&excluded.has(c.keyId))return fail();
 if(single&&multipart&&(single.keyId===multipart.keyId||single.applicationKey===multipart.applicationKey||single.destinationId!==multipart.destinationId||destinationFingerprint(mode,single)!==destinationFingerprint(mode,multipart)))return fail();
 const c=single??multipart;
 if(!c)return fail();
 const binding:CleanupBinding=Object.freeze({destinationId:c.destinationId,mode,fingerprint:destinationFingerprint(mode,c)});
 const removal=single?createB2RemovalStore(byosTransferAdapterConfig(single),http):undefined;
 const multipartStore=multipart?createB2MultipartCleanupStore(byosTransferAdapterConfig(multipart),http):undefined;
 const capabilities=Object.freeze({applicant:review.applicant===true,output:review.output===true,multipart:review.multipart===true});
 let active=false;
 async function run<T>(target:string,signal:AbortSignal,work:(client:ReturnType<typeof createHostedAttachmentMachineClient>)=>Promise<T>){
  if(!id(target)||!signal||signal.aborted||active)return fail();
  active=true;
  try{
   // New token/client per explicit invocation; no cross-request refresh or
   // provider I/O state. SQL admission precedes every provider operation.
   return await work(createHostedAttachmentMachineClient(machine,http));
  }catch{return fail();}
  finally{active=false;}
 }
 function singleRun(kind:'applicant'|'output',reservationId:string,signal:AbortSignal){
  if(!removal)return fail();
  return run(reservationId,signal,client=>reconcileAttachmentRemoval(reservationId,createHttpCleanupRepository(client,binding,kind),id=>id===binding.destinationId?removal:undefined,signal));
 }
 return Object.freeze({
  capabilities,
  ...(capabilities.applicant?{applicant:(reservationId:string,signal=AbortSignal.timeout(30000))=>singleRun('applicant',reservationId,signal)}:{}),
  ...(capabilities.output?{output:(reservationId:string,signal=AbortSignal.timeout(30000))=>singleRun('output',reservationId,signal)}:{}),
  ...(capabilities.multipart?{multipart:(sessionId:string,signal=AbortSignal.timeout(60000))=>run(sessionId,signal,client=>{
   if(!multipartStore)return fail();
   return createMultipartCleanupCoordinator(binding,createHttpMultipartCleanupRepository(client,binding),createHttpMultipartRecoveryRepository(client,binding),multipartStore)(sessionId,signal);
  })}:{})
 });
}
