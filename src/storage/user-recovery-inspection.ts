// Closed private operator adapter. Uses actual user token and signed job calls.
// Caller must supply a trusted live-session verifier and separately scoped
// inspection credentials; no public route or provider mutation.
import {createUserStorageProofSigner,type UserRecoveryOperation} from './user-storage-proof.ts';
import {createRecoveryInspector} from './recovery-inspector.ts';
import {machineJsonRequest} from './machine-json-response.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {ByosTransferConfig,DestinationMode} from './destination-manifest.ts';
const fail=():never=>{throw Error('USER_RECOVERY_UNCONFIRMED');};
const uuid=/^[a-f0-9]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
type Config=Readonly<{url:string;publishableKey:string;proofKey:Uint8Array;destination:ByosTransferConfig;mode:DestinationMode;verify:(token:string)=>Promise<VerifiedActor>;rpcHttp:typeof fetch;providerHttp:typeof fetch}>;
export function createUserRecoveryInspection(config:Config){
 if(!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(config.url)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(config.publishableKey)||typeof config.verify!=='function'||typeof config.rpcHttp!=='function')return fail();
 const sign=createUserStorageProofSigner(config.proofKey),inspect=createRecoveryInspector(config.destination,config.mode,config.providerHttp);
 return async(jobId:string,token:string,signal:AbortSignal)=>{
  if(!uuid.test(jobId)||! /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token)||token.length>8192||signal.aborted)return fail();
  const actor=Object.freeze({...await config.verify(token)}),assertion=crypto.randomUUID();
  if(!uuid.test(actor.principalId)||!uuid.test(actor.sessionId))return fail();
  async function rpc(op:UserRecoveryOperation,name:string,args:Record<string,unknown>){
   if(signal.aborted)return fail();
   const current=await config.verify(token);
   if(current.principalId!==actor.principalId||current.sessionId!==actor.sessionId||signal.aborted)return fail();
   const body=await sign(op,actor,{p_job:jobId,p_assertion:assertion,...args});
   return machineJsonRequest(config.rpcHttp,config.url+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:config.publishableKey,authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify(body)},65536,AbortSignal.any([signal,AbortSignal.timeout(10000)]));
  }
  const work=await rpc('tw_attachment_http_recovery_open_user','tw_user_recovery_open_v4',{});
  const evidence=await inspect(work,jobId,signal);
  if(await rpc('tw_attachment_http_recovery_observe_user','tw_user_recovery_observe_v4',evidence)!==true)return fail();
  return Object.freeze({status:'observed-held' as const});
 };
}
