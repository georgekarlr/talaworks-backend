// Inactive server-side composition. No route registration, environment
// discovery, token issuance or provider client construction at module load.
// The caller must supply a request-bound user RPC port and broker-scoped
// provider transport; no legacy or default fetch fallback.
import {createHash} from 'node:crypto';
import type {CanonicalStoragePorts} from './user-storage-rpc.ts';
import {buildDestinationManifest,parseScopedByosKeyConfig,type ByosTransferConfig} from './destination-manifest.ts';
import {createStorageRepositoryScope,type VerifyStorageActor} from './user-storage-repository-scope.ts';
import {createUserStorageDomainRepositories} from './user-storage-domain-repositories.ts';
import {createCanonicalSingleTransfer} from './canonical-single-transfer.ts';
import {createCanonicalMultipartTransfer} from './canonical-multipart-transfer.ts';
import {createOwnedBodyBoundary,type OwnedBody} from './owned-binary-body.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {MultipartScope} from './multipart-orchestrator.ts';
import type {PartGeometry,PartIntent} from './multipart-contract.ts';
const fail=():never=>{throw Error('USER_STORAGE_TRANSFER_UNAVAILABLE');};
const singleBodies=createOwnedBodyBoundary(fail),partBodies=createOwnedBodyBoundary(fail);
export const createCanonicalTransferBodyCollector=singleBodies.collector;
export const createCanonicalPartBodyCollector=partBodies.collector;
export type UserStorageTransferRuntimeConfig=Readonly<{
 ports:CanonicalStoragePorts;
 actor:VerifiedActor;verify:VerifyStorageActor;signal:AbortSignal;
 managed:readonly ByosTransferConfig[];byos:readonly ByosTransferConfig[];
 intentKey:Uint8Array;providerHttp:typeof fetch;
}>;
type SingleInput=Parameters<ReturnType<typeof createCanonicalSingleTransfer>['transfer']>[0];
type OwnedSingleInput=Omit<SingleInput,'bytes'>&{body:OwnedBody};
export function createUserStorageTransferRuntime(config:UserStorageTransferRuntimeConfig){
 if(!config||typeof config.ports?.rpc!=='function'||!config.ports.client||
  typeof config.providerHttp!=='function'||!(config.intentKey instanceof Uint8Array)||
  config.intentKey.byteLength!==32||config.intentKey.every(x=>x===0)||
  !Array.isArray(config.managed)||!Array.isArray(config.byos)||
  config.managed.length+config.byos.length<1||config.managed.length+config.byos.length>32)return fail();
 const managed=Object.freeze(config.managed.map(x=>Object.freeze(parseScopedByosKeyConfig(x))));
 const byos=Object.freeze(config.byos.map(x=>Object.freeze(parseScopedByosKeyConfig(x))));
 const manifest=Object.freeze(buildDestinationManifest(managed,byos).map(x=>Object.freeze(x)));
 const requestSignal=config.signal;
 const scope=createStorageRepositoryScope(config.verify,manifest,config.actor,requestSignal);
 const domain=createUserStorageDomainRepositories(config.ports.client,scope);
 const verifyActor=async()=>{
  const current=await scope.argumentsFor();
  return {principalId:current.p_actor,sessionId:current.p_session};
 };
 const common={managed,byos,verifyActor,rpc:config.ports.rpc,intentKey:new Uint8Array(config.intentKey),providerHttp:config.providerHttp};
 const single=createCanonicalSingleTransfer(common),multi=createCanonicalMultipartTransfer(common);
 function combined(operation:AbortSignal){
  if(requestSignal.aborted||operation.aborted)return fail();
  return AbortSignal.any([requestSignal,operation]);
 }
 function binary<T>(signal:AbortSignal,run:(signal:AbortSignal)=>Promise<T>){
  return scope.run(async()=>{
   const bounded=combined(signal);
   await verifyActor();
   if(bounded.aborted)return fail();
   const result=await run(bounded);
   if(bounded.aborted)return fail();
   return result;
  });
 }
 const multipart=Object.freeze({
  begin:(s:MultipartScope,signal:AbortSignal)=>binary(signal,x=>multi.begin(s,x)),
  status:(s:MultipartScope,sid:string,signal:AbortSignal)=>binary(signal,x=>multi.status(s,sid,x)),
  uploadPart:(s:MultipartScope,sid:string,intent:PartIntent,bytes:Uint8Array,signal:AbortSignal)=>
   binary(signal,x=>multi.uploadPart(s,sid,intent,bytes,x)),
  uploadOwnedPart:(s:MultipartScope,sid:string,g:PartGeometry,body:OwnedBody,signal:AbortSignal)=>binary(signal,x=>{
   const bytes=partBodies.consume(body);
   if(!g||Object.keys(g).sort().join(',')!=='bytes,offset,partNumber'||g.bytes!==bytes.byteLength)return fail();
   return multi.uploadPart(s,sid,{...g,sha1:createHash('sha1').update(bytes).digest('hex'),sha256:createHash('sha256').update(bytes).digest('hex')},bytes,x);
  }),
  finish:(s:MultipartScope,sid:string,signal:AbortSignal)=>binary(signal,x=>multi.finish(s,sid,x)),
  commit:(s:MultipartScope,sid:string,signal:AbortSignal)=>binary(signal,x=>multi.commit(s,sid,x))
 });
 return Object.freeze({
  manifest,domain,
  transfer:(input:SingleInput,signal:AbortSignal)=>binary(signal,x=>single.transfer(input,x)),
  transferOwned:(input:OwnedSingleInput,signal:AbortSignal)=>binary(signal,x=>{
   const {body,...request}=input;
   return single.transfer({...request,bytes:singleBodies.consume(body)},x);
  }),
  multipart
 });
}
