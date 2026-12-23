// Fixed v2 transfer-only RPC inventory. No generic path or legacy fallback.
import {createMachineTransport,type MachineConfig,type MachineTokenProvider} from './attachment-http-identity.ts';
const fail=():never=>{throw Error('CANONICAL_MACHINE_RPC_UNAVAILABLE');};
import {CANONICAL_TRANSFER_RPC_NAMES as names,type CanonicalTransferRpc} from './canonical-transfer-rpc-contract.ts';
export {names as CANONICAL_TRANSFER_RPC_NAMES,type CanonicalTransferRpc};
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
