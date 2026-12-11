// Request-owned real-user RPC client. No Auth login, service-role key,
// arbitrary RPC paths, retry, or signing route.
import {createUserStorageProofSigner,type UserStorageOperation} from './user-storage-proof.ts';
import {USER_STORAGE_OPERATION_CONTRACT as CONTRACT} from './user-storage-operation-contract.ts';
import {CANONICAL_TRANSFER_RPC_NAMES,type CanonicalTransferRpc} from './canonical-transfer-rpc-contract.ts';
import {storageJsonRequest} from './storage-json-response.ts';
import type {VerifiedActor} from './transfer-repository.ts';
const fail=():never=>{throw Error('USER_STORAGE_RPC_UNAVAILABLE');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const recordOnly=new Set<UserStorageOperation>(['tw_attachment_http_v2_observe_single','tw_attachment_http_v2_unknown_single','tw_attachment_http_v2_multipart_observe','tw_attachment_http_v2_multipart_unknown']);
const readOperations=new Set<UserStorageOperation>(['tw_attachment_http_resolve_scope','tw_attachment_http_read_target','tw_attachment_http_file_control','tw_attachment_http_file_form','tw_attachment_http_released_output_page','tw_attachment_http_released_output_target','tw_attachment_http_staff_output_page','tw_attachment_http_v2_receipt','tw_attachment_http_v2_multipart_discover','tw_attachment_http_v2_multipart_work']);
export function userStorageRpcAllowed(name:string,readOnly=false){
 return (Object.keys(CONTRACT) as UserStorageOperation[]).some(op=>CONTRACT[op].publicRpc===name&&(!readOnly||readOperations.has(op)));
}
export type UserStorageRequestConfig=Readonly<{
 url:string;publishableKey:string;authorization:string;actor:VerifiedActor;proofKey:Uint8Array;signal:AbortSignal;
}>;
// Structural port keeps user transport independent of legacy machine client.
type OperationPort=(op:string,args:Record<string,unknown>)=>Promise<unknown>;
export type CanonicalDomainClient=Readonly<{
 transfer:OperationPort;outputTransfer:OperationPort;lifecycle:OperationPort;
 staffOutput:OperationPort;releasedOutput:OperationPort;
}>;
export type CanonicalStoragePorts=Readonly<{client:CanonicalDomainClient;rpc:CanonicalTransferRpc}>;
export type StorageScopePayload=Readonly<{
 p_kind:'submission'|'applicant_group'|'staff_group';
 p_org:string|null;p_group:string|null;p_submission:string|null;
}>;
export type UserStorageRequestPorts=CanonicalStoragePorts&Readonly<{
 resolveScope:(payload:StorageScopePayload)=>Promise<unknown>;
}>;
export function createUserStoragePorts(config:UserStorageRequestConfig,http:typeof fetch):UserStorageRequestPorts{
 const url=config.url,apikey=config.publishableKey,authorization=config.authorization,signal=config.signal;
 const actor=Object.freeze({...config.actor});
 if(!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(url)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(apikey)||
 !/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(authorization)||authorization.length>8200||
 !uuid.test(actor.principalId)||!uuid.test(actor.sessionId)||signal.aborted||typeof http!=='function')return fail();
 const sign=createUserStorageProofSigner(config.proofKey);
 async function call(op:UserStorageOperation,args:Record<string,unknown>){
  if(signal.aborted||!Object.hasOwn(CONTRACT,op)||!args||typeof args!=='object'||Array.isArray(args))return fail();
  const {p_actor,p_session,...payload}=args;
  if(recordOnly.has(op)){
   if(Object.hasOwn(args,'p_actor')||Object.hasOwn(args,'p_session'))return fail();
  }else if(p_actor!==actor.principalId||p_session!==actor.sessionId)return fail();
  const entry=CONTRACT[op],fields=Object.keys(payload).sort().join(',');
  if(fields!==entry.fields.join(',')||Object.values(payload).some(v=>v===undefined))return fail();
  const proof=await sign(op,actor,payload);
  if(signal.aborted)return fail();
  const response=await storageJsonRequest(http,url+'/rest/v1/rpc/'+entry.publicRpc,{method:'POST',headers:{apikey,authorization,'content-type':'application/json'},body:JSON.stringify(proof)},op==='tw_attachment_http_released_output_page'?131072:65536,AbortSignal.any([signal,AbortSignal.timeout(10000)]));
  if(signal.aborted||entry.returns==='boolean'&&typeof response!=='boolean')return fail();
  return response;
 }
 const client:CanonicalDomainClient={
  transfer:(op,args)=>op==='reserve'?call('tw_attachment_http_reserve',args):op==='downloadTarget'?call('tw_attachment_http_read_target',args):Promise.reject(Error('LEGACY_MUTATION_DENIED')),
  outputTransfer:(op,args)=>op==='reserve'?call('tw_attachment_http_output_reserve',args):Promise.reject(Error('LEGACY_MUTATION_DENIED')),
  lifecycle:(op,args)=>{const names={control:'tw_attachment_http_file_control',form:'tw_attachment_http_file_form',open:'tw_attachment_http_file_open',create:'tw_attachment_http_file_create',command:'tw_attachment_http_file_command'} as const;return Object.hasOwn(names,op)?call(names[op as keyof typeof names],args):Promise.reject(Error('USER_STORAGE_RPC_UNAVAILABLE'));},
  staffOutput:(op,args)=>op==='page'?call('tw_attachment_http_staff_output_page',args):op==='command'?call('tw_attachment_http_staff_output_command',args):Promise.reject(Error('USER_STORAGE_RPC_UNAVAILABLE')),
  releasedOutput:(op,args)=>op==='page'?call('tw_attachment_http_released_output_page',args):op==='target'?call('tw_attachment_http_released_output_target',args):Promise.reject(Error('USER_STORAGE_RPC_UNAVAILABLE'))
 };
 const rpc:CanonicalTransferRpc=(op,args)=>Object.hasOwn(CANONICAL_TRANSFER_RPC_NAMES,op)?call(CANONICAL_TRANSFER_RPC_NAMES[op],args):Promise.reject(Error('USER_STORAGE_RPC_UNAVAILABLE'));
 return Object.freeze({client:Object.freeze(client),rpc,resolveScope:(payload:StorageScopePayload)=>{
  if(!payload||Object.keys(payload).sort().join(',')!=='p_group,p_kind,p_org,p_submission')return fail();
  const {p_kind,p_org,p_group,p_submission}=payload;
  if(p_kind==='submission'?(p_org!==null||p_group!==null||typeof p_submission!=='string'||!uuid.test(p_submission)):
    !['applicant_group','staff_group'].includes(p_kind)||typeof p_org!=='string'||!uuid.test(p_org)||typeof p_group!=='string'||!uuid.test(p_group)||p_submission!==null)return fail();
  return call('tw_attachment_http_resolve_scope',{p_kind,p_org,p_group,p_submission,p_actor:actor.principalId,p_session:actor.sessionId});
 }});
}
