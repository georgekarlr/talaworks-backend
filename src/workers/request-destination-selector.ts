// Request-owned destination selection. No provider credentials in RPC,
// response, browser, database, or logs. Signed scope is built only from
// the already admitted exact route, never from arbitrary request JSON.
import {destinationFingerprint,parseScopedByosKeyConfig,type ByosTransferConfig,type RuntimeDestination} from '../storage/destination-manifest.ts';
import {createUserStorageProofSigner} from '../storage/user-storage-proof.ts';
import {machineJsonRequest} from '../storage/machine-json-response.ts';
import type {CanonicalStorageRuntimeConfig} from '../storage/canonical-storage-runtime.ts';
import type {OnlineConfig} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import {storageRoute,hostedStorageAdmission} from './storage-routes.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
const fail=():never=>{throw Error('REQUEST_DESTINATION_UNAVAILABLE');};
const uuid='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const sub=new RegExp('^/api/v1/data-submissions/('+uuid+')/');
const form=new RegExp('^/api/v1/file-intake/('+uuid+')/('+uuid+')/(?:form|drafts)$');
const control=new RegExp('^/api/v1/organizations/('+uuid+')/group-directory/('+uuid+')/file-intake-control$');
type Storage=Omit<CanonicalStorageRuntimeConfig,'machine'>;
export function createRequestDestinationSelector(storage:Storage,proofKey:Uint8Array,base:OnlineConfig){
 const index=new Map<string,{entry:RuntimeDestination;config:ByosTransferConfig}>();
 for(const [mode,rows] of [['talaworks_managed',storage.managed??[]],['byos',storage.byos??[]]] as const){
  for(const raw of rows){
   const config=Object.freeze(parseScopedByosKeyConfig(raw));
   if(index.has(config.destinationId))return fail();
   index.set(config.destinationId,{entry:Object.freeze({destinationId:config.destinationId,mode,fingerprint:destinationFingerprint(mode,config)}),config});
  }
 }
 if(index.size<1||index.size>1024)return fail();
 const sign=createUserStorageProofSigner(proofKey),review=Object.freeze({...storage.review}),intentKey=new Uint8Array(storage.intentKey);
 return async(request:Request,actor:VerifiedActor,http:typeof fetch,signal:AbortSignal):Promise<Storage>=>{
  const u=new URL(request.url),authorization=request.headers.get('authorization');
  if(u.origin!==API_ORIGIN||!storageRoute(u.pathname)||!hostedStorageAdmission(u.pathname,request.method)||!authorization||signal.aborted)return fail();
  const s=sub.exec(u.pathname),f=form.exec(u.pathname),c=control.exec(u.pathname);
  const payload=s?{p_kind:'submission',p_org:null,p_group:null,p_submission:s[1]}:
   f?{p_kind:'applicant_group',p_org:f[1],p_group:f[2],p_submission:null}:
   c?{p_kind:'staff_group',p_org:c[1],p_group:c[2],p_submission:null}:null;
  if(!payload)return fail();
  const proof=await sign('tw_attachment_http_resolve_scope',actor,payload);
  const result=await machineJsonRequest(http,base.url+'/rest/v1/rpc/tw_user_storage_resolve_scope',{method:'POST',headers:{apikey:base.publishableKey,authorization,'content-type':'application/json'},body:JSON.stringify(proof)},16384,AbortSignal.any([signal,AbortSignal.timeout(10000)]));
  if(!Array.isArray(result)||result.length<1||result.length>32||signal.aborted)return fail();
  const managed:ByosTransferConfig[]=[],byos:ByosTransferConfig[]=[],seen=new Set<string>();
  for(const row of result){
   if(!row||typeof row!=='object'||Object.keys(row).sort().join(',')!=='destinationId,fingerprint,mode'||typeof row.destinationId!=='string'||seen.has(row.destinationId))return fail();
   const configured=index.get(row.destinationId);
   if(!configured||configured.entry.mode!==row.mode||configured.entry.fingerprint!==row.fingerprint)return fail();
   seen.add(row.destinationId);
   (row.mode==='talaworks_managed'?managed:byos).push(configured.config);
  }
  return Object.freeze({review,intentKey,managed:Object.freeze(managed),byos:Object.freeze(byos)});
 };
}
