// Unregistered real-user storage composition. The production entrypoint
// remains compatibility-only. A trusted admission broker must supply the
// normalized request, verified actor, bounded transports and deadline.
import {createUserSessionStorageRuntime,type CanonicalStorageRuntimeConfig} from '../storage/canonical-storage-runtime.ts';
import {composeHttpStorageApi} from '../http/http-storage-api.ts';
import {hostedApplicationBridge} from './hosted-application-bridge.ts';
import {storageRoute,hostedStorageAdmission} from './storage-routes.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import type {OnlineConfig} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
const fail=():never=>{throw Error('USER_STORAGE_CANDIDATE_UNAVAILABLE');};
export type UserStorageCandidateConfig=Readonly<{
 base:OnlineConfig;storage:Omit<CanonicalStorageRuntimeConfig,'machine'>;proofKey:Uint8Array;
}>;
export function createUserStorageCandidate(config:UserStorageCandidateConfig){
 if(!config.base.allowedOrigin||!(config.proofKey instanceof Uint8Array)||config.proofKey.length!==32||config.proofKey.every(x=>x===0))return fail();
 const base=Object.freeze({...config.base}),proofKey=new Uint8Array(config.proofKey),storage=config.storage;
 return async function execute(request:Request,actor:VerifiedActor,transports:Readonly<{identity:typeof fetch;rpc:typeof fetch;provider:typeof fetch}>,context:{bindings:unknown;ctx:unknown},deadline:AbortSignal){
  const u=new URL(request.url),authorization=request.headers.get('authorization');
  if(u.origin!==API_ORIGIN||!storageRoute(u.pathname)||!hostedStorageAdmission(u.pathname,request.method)||!authorization||request.signal.aborted||deadline.aborted)return fail();
  const signal=AbortSignal.any([request.signal,deadline]);
  const runtime=createUserSessionStorageRuntime(storage,{url:base.url,publishableKey:base.publishableKey,authorization,actor,proofKey,signal},transports.rpc,transports.provider);
  if(!runtime)return fail();
  return hostedApplicationBridge(request,actor,composeHttpStorageApi(base,runtime),transports.identity,context);
 };
}
