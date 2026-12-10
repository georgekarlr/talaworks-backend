import {machineJsonRequest} from './machine-json-response.ts';
import {createLocalJWKSet,jwtVerify,type JWTPayload,type JSONWebKeySet} from 'jose';
export type MachinePurpose='transfer'|'cleanup';
const roles={transfer:'tw_attachment_http_transfer',cleanup:'tw_attachment_http_cleanup'} as const;
const probes={transfer:'tw_attachment_http_transfer_probe',cleanup:'tw_attachment_http_cleanup_probe'} as const;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const fail=():never=>{throw new Error('ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE');};
export function machineClaimsAccepted(claims:JWTPayload,purpose:MachinePurpose,subject:string,issuer:string,now:number):boolean{
 return Object.hasOwn(roles,purpose)&&uuid.test(subject)&&claims.sub===subject&&claims.iss===issuer&&claims.aud==='authenticated'&&claims.role===roles[purpose]&&claims.is_anonymous===false&&
 typeof claims.session_id==='string'&&uuid.test(claims.session_id)&&typeof claims.iat==='number'&&Number.isSafeInteger(claims.iat)&&typeof claims.exp==='number'&&Number.isSafeInteger(claims.exp)&&
 claims.iat<=now&&claims.exp>now&&claims.exp>claims.iat&&claims.exp-claims.iat<=300;
}
export type MachineConfig={reviewed:boolean;url:string;publishableKey:string;purpose:MachinePurpose;subject:string};
export type MachineTokenProvider=()=>Promise<string>;
const multipartCleanupOperations={
 "begin": "tw_attachment_http_multipart_cleanup_begin",
 "absent": "tw_attachment_http_multipart_cleanup_absent",
 "recoveryTarget": "tw_attachment_http_multipart_recovery_target",
 "recordRecovered": "tw_attachment_http_multipart_record_recovered",
 "release": "tw_attachment_http_multipart_release_capacity"
} as const;
export type MultipartCleanupHttpOperation=keyof typeof multipartCleanupOperations;
const cleanupOperations={
 applicantTarget:'tw_attachment_http_cleanup_applicant_target',
 applicantFinish:'tw_attachment_http_cleanup_applicant_finish',
 outputTarget:'tw_attachment_http_cleanup_output_target',
 outputFinish:'tw_attachment_http_cleanup_output_finish',
} as const;
export type CleanupHttpOperation=keyof typeof cleanupOperations;
const transferOperations={
 reserve:'tw_attachment_http_reserve',
 claim:'tw_attachment_http_claim',
 recordStored:'tw_attachment_http_record_stored',
 commitVerified:'tw_attachment_http_commit_verified',
 downloadTarget:'tw_attachment_http_read_target',
} as const;
export type TransferHttpOperation=keyof typeof transferOperations;
const lifecycleOperations={
 control:'tw_attachment_http_file_control',
 open:'tw_attachment_http_file_open',
 form:'tw_attachment_http_file_form',
 create:'tw_attachment_http_file_create',
 command:'tw_attachment_http_file_command',
} as const;
export type LifecycleHttpOperation=keyof typeof lifecycleOperations;
const multipartOperations={
 begin:'tw_attachment_http_multipart_begin',
 work:'tw_attachment_http_multipart_work',
 record:'tw_attachment_http_multipart_record',
 lookup:'tw_attachment_http_multipart_lookup',
 commit:'tw_attachment_http_multipart_commit',
} as const;
export type MultipartHttpOperation=keyof typeof multipartOperations;
const staffMultipartOperations={
 begin:'tw_attachment_http_staff_multipart_begin',
 work:'tw_attachment_http_staff_multipart_work',
 record:'tw_attachment_http_staff_multipart_record',
 lookup:'tw_attachment_http_staff_multipart_lookup',
 commit:'tw_attachment_http_staff_multipart_commit',
} as const;
const releasedOutputOperations={
 page:'tw_attachment_http_released_output_page',
 target:'tw_attachment_http_released_output_target',
} as const;
export type ReleasedOutputHttpOperation=keyof typeof releasedOutputOperations;
const staffOutputOperations={
 page:'tw_attachment_http_staff_output_page',
 command:'tw_attachment_http_staff_output_command',
} as const;
export type StaffOutputHttpOperation=keyof typeof staffOutputOperations;
const outputTransferOperations={
 "reserve": "tw_attachment_http_output_reserve",
 "claim": "tw_attachment_http_output_claim",
 "recordStored": "tw_attachment_http_output_record_stored",
 "commitVerified": "tw_attachment_http_output_commit_verified"
} as const;
export type OutputTransferHttpOperation=keyof typeof outputTransferOperations;
// Internal shared transport: the token endpoint and RPC client use identical validation.
export function createMachineTransport(config:MachineConfig,http:typeof fetch=fetch){
 if(config.reviewed!==true||!Object.hasOwn(roles,config.purpose)||!uuid.test(config.subject)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(config.publishableKey))return fail();
 const origin=new URL(config.url);
 if(origin.protocol!=='https:'||!(/^[a-z0-9]+\.supabase\.co$/.test(origin.hostname))||origin.username||origin.password||origin.port||origin.pathname!=='/'||origin.search||origin.hash)return fail();
 const issuer=origin.origin+'/auth/v1', {purpose,subject,publishableKey}=config;
 const request=async(path:string,init:RequestInit,limit:number)=>{
  return machineJsonRequest(http,origin.origin+path,init,limit,AbortSignal.timeout(10000));
 };
 async function verifyToken(token:string){
  if(typeof token!=='string'||token.length>8192||!(/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token)))return fail();
  // No API key, bearer token, or user data on the JWKS request. Fixed origin,
  // bounded response and no redirects; no cross-request authorization cache.
  const keys=await request('/auth/v1/.well-known/jwks.json',{method:'GET'},32768);
  if(!keys||typeof keys!=='object'||!Array.isArray((keys as JSONWebKeySet).keys)||(keys as JSONWebKeySet).keys.length<1||(keys as JSONWebKeySet).keys.length>16)return fail();
  const {payload}=await jwtVerify(token,createLocalJWKSet(keys as JSONWebKeySet),{issuer,audience:'authenticated',algorithms:['ES256','RS256'],requiredClaims:['sub','iat','exp','session_id']});
  if(!machineClaimsAccepted(payload,purpose,subject,issuer,Math.floor(Date.now()/1000)))return fail();
  return payload as JWTPayload & {exp:number;session_id:string};
 }
 return {request,verifyToken,purpose,subject,publishableKey};
}

/** Candidate only: no credential issuance, no production bindings or routes.
 * The named RPCs are a proposed contract, not existing live functions.
 * The caller must supply a server-owned token provider, never browser input.
 */
export function createAttachmentMachineClient(config:MachineConfig,tokenProvider:MachineTokenProvider,http:typeof fetch=fetch){
 const {request,verifyToken,purpose,publishableKey}=createMachineTransport(config,http);
 async function authenticatedToken(){
  const token=await tokenProvider();
  await verifyToken(token);
  return token;
 }
 async function rpc(name:string,args:Record<string,unknown>,responseLimit=65536){
  try{
   const body=JSON.stringify(args);
   if(new TextEncoder().encode(body).length>16384)return fail();
   const token=await authenticatedToken();
   return await request('/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:publishableKey,authorization:'Bearer '+token,'content-type':'application/json'},body},responseLimit);
  }catch{return fail();}
 }
 return {
  async probe():Promise<boolean>{try{return await rpc(probes[purpose],{})===true;}catch{return false;}},
  // Deliberately not an arbitrary path proxy. Cleanup cannot call transfer RPCs.
  async multipartCleanup(operation:MultipartCleanupHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='cleanup'||!Object.hasOwn(multipartCleanupOperations,operation))return fail();
   return rpc(multipartCleanupOperations[operation],args);
  },
  async cleanup(operation:CleanupHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='cleanup'||!Object.hasOwn(cleanupOperations,operation))return fail();
   return rpc(cleanupOperations[operation],args);
  },
  async outputTransfer(operation:OutputTransferHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='transfer'||!Object.hasOwn(outputTransferOperations,operation))return fail();
   return rpc(outputTransferOperations[operation],args);
  },
  async releasedOutput(operation:ReleasedOutputHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='transfer'||!Object.hasOwn(releasedOutputOperations,operation))return fail();
   // A 100-row page with escaped 80-code-unit labels can exceed 64 KiB.
   // Only this bounded page projection needs the larger response envelope.
   return rpc(releasedOutputOperations[operation],args,operation==='page'?131072:65536);
  },
  async staffOutput(operation:StaffOutputHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='transfer'||!Object.hasOwn(staffOutputOperations,operation))return fail();
   return rpc(staffOutputOperations[operation],args);
  },
  async staffMultipart(operation:MultipartHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='transfer'||!Object.hasOwn(staffMultipartOperations,operation))return fail();
   return rpc(staffMultipartOperations[operation],args);
  },
  async multipart(operation:MultipartHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='transfer'||!Object.hasOwn(multipartOperations,operation))return fail();
   return rpc(multipartOperations[operation],args);
  },
  async lifecycle(operation:LifecycleHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='transfer'||!Object.hasOwn(lifecycleOperations,operation))return fail();
   return rpc(lifecycleOperations[operation],args);
  },
  async transfer(operation:TransferHttpOperation,args:Record<string,unknown>):Promise<unknown>{
   if(purpose!=='transfer'||!Object.hasOwn(transferOperations,operation))return fail();
   return rpc(transferOperations[operation],args);
  },
 };
}
export function createAttachmentIdentityProbe(config:MachineConfig,tokenProvider:MachineTokenProvider,http:typeof fetch=fetch){
 return createAttachmentMachineClient(config,tokenProvider,http).probe;
}

// Transport defense in depth: exact operational RPC inventory, excluding
// identity probes. The machine client and SQL authorization remain authoritative.
export function machineOperationalRpcAllowed(purpose:MachinePurpose,name:string):boolean{
 const groups=purpose==='transfer'?[transferOperations,lifecycleOperations,multipartOperations,staffMultipartOperations,releasedOutputOperations,staffOutputOperations,outputTransferOperations]:purpose==='cleanup'?[cleanupOperations,multipartCleanupOperations]:[];
 return groups.some(g=>Object.values(g).some(v=>v===name));
}

// Only the retained canonical domain operations, not the retired direct
// claim/record/commit, multipart, probe or cleanup interfaces.
export function canonicalDomainRpcAllowed(name:string,readOnly=false):boolean{
 const reads=[transferOperations.downloadTarget,lifecycleOperations.control,lifecycleOperations.form,
  staffOutputOperations.page,releasedOutputOperations.page,releasedOutputOperations.target];
 const writes=[transferOperations.reserve,outputTransferOperations.reserve,lifecycleOperations.open,
  lifecycleOperations.create,lifecycleOperations.command,staffOutputOperations.command];
 return reads.some(v=>v===name)||!readOnly&&writes.some(v=>v===name);
}
