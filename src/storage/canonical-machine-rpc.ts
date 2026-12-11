// Fixed v2 transfer-only RPC inventory. No generic path or legacy fallback.
import {createMachineTransport,type MachineConfig,type MachineTokenProvider} from './attachment-http-identity.ts';
const fail=():never=>{throw Error('CANONICAL_MACHINE_RPC_UNAVAILABLE');};
export const CANONICAL_TRANSFER_RPC_NAMES={claim:'tw_attachment_http_v2_claim',spend:'tw_attachment_http_v2_spend',observe:'tw_attachment_http_v2_observe_single',unknown:'tw_attachment_http_v2_unknown_single',publish:'tw_attachment_http_v2_publish_single',receipt:'tw_attachment_http_v2_receipt',multipartDiscover:'tw_attachment_http_v2_multipart_discover',multipartWork:'tw_attachment_http_v2_multipart_work',multipartSpend:'tw_attachment_http_v2_multipart_spend',multipartObserve:'tw_attachment_http_v2_multipart_observe',multipartUnknown:'tw_attachment_http_v2_multipart_unknown',multipartPublish:'tw_attachment_http_v2_multipart_publish'} as const;
const names=CANONICAL_TRANSFER_RPC_NAMES;
export type CanonicalTransferRpc=(op:keyof typeof CANONICAL_TRANSFER_RPC_NAMES,args:Record<string,unknown>)=>Promise<unknown>;
export function createCanonicalMachineRpc(config:MachineConfig,token:MachineTokenProvider,http:typeof fetch){
 if(config.purpose!=='transfer')return fail();
 const t=createMachineTransport(config,http);
 return async(op:keyof typeof names,args:Record<string,unknown>)=>{
  if(!Object.hasOwn(names,op))return fail();
  const body=JSON.stringify(args);
  if(new TextEncoder().encode(body).byteLength>16384)return fail();
  const bearer=await token();await t.verifyToken(bearer);
  return t.request('/rest/v1/rpc/'+names[op],{method:'POST',headers:{apikey:t.publishableKey,authorization:'Bearer '+bearer,'content-type':'application/json'},body},65536);
 };
}

// The same inventory used by the client, with the read-side subset.
export function canonicalTransferRpcAllowed(name:string,readOnly=false):boolean{
 return readOnly
  ? name===names.multipartWork||name===names.multipartDiscover||name===names.receipt
  : Object.values(names).some(v=>v===name);
}
