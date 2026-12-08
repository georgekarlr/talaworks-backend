// Candidate applicant commit service. No provider read or mutation on receipt replay.
import {bindHttpMultipart,createHttpMultipartRepository,multipartScopeArgs,type MultipartMachineClient} from './http-multipart-repository.ts';
import {createMultipartReadback} from './multipart-readback.ts';
import {multipartCommitReceipt,type MultipartReadBinding,type MultipartCommitReceipt} from './multipart-commit.ts';
import {validateMultipartScope,type MultipartScope} from './multipart-orchestrator.ts';
import type {VerifiedActor} from './transfer-repository.ts';
const fail=():never=>{throw Error('MULTIPART_COMMIT_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
export function createHttpMultipartCommit(client:MultipartMachineClient,verify:()=>Promise<VerifiedActor>,bindings:readonly MultipartReadBinding[],now=Date.now){
 const context=bindHttpMultipart(verify,bindings);
 const stores=bindings.map(b=>{if(b.store.destinationId!==b.destinationId)return fail();return {...b};});
 const repo=createHttpMultipartRepository(client,context);
 const readback=createMultipartReadback(repo,(destinationId,mode,fingerprint)=>stores.find(b=>b.destinationId===destinationId&&b.mode===mode&&b.fingerprint===fingerprint)?.store,now);
 function live(signal:AbortSignal,expiresAt?:number){const t=now();if(signal.aborted||!Number.isFinite(t)||expiresAt!==undefined&&t>=expiresAt)return fail();}
 return async(input:MultipartScope,sessionId:string,signal:AbortSignal):Promise<MultipartCommitReceipt>=>{
  try{
   const s=validateMultipartScope(input),scope=multipartScopeArgs(s);
   if(!id(sessionId))return fail();live(signal);
   const lookupArgs={...await context.actorArgs(),...scope,p_session:sessionId};live(signal);
   const prior=await client.multipart('lookup',lookupArgs);
   if(prior!==null)return multipartCommitReceipt(prior,s);
   live(signal);
   const e=await readback(s,sessionId,signal);
   if(e.sessionId!==sessionId||JSON.stringify(multipartScopeArgs(e.scope))!==JSON.stringify(scope)||!context.bound.some(b=>b.destinationId===e.destinationId&&b.mode===e.mode&&b.fingerprint===e.fingerprint))return fail();
   live(signal,e.expiresAt);
   const args={...await context.actorArgs(),...scope,p_session:sessionId,p_attempt:e.transferAttemptId,p_object:e.objectId,p_destination:e.destinationId,p_fingerprint:e.fingerprint,p_mode:e.mode,p_generation:e.generation,p_bytes:e.bytes,p_sha256:e.sha256,p_expires_ms:e.expiresAt};
   live(signal,e.expiresAt);
   return multipartCommitReceipt(await client.multipart('commit',args),s,e.bytes);
  }catch{return fail();}
 };
}
