import {createHash,timingSafeEqual} from 'node:crypto';
import {parseMultipartWork,validateMultipartScope,type MultipartRepository,type MultipartScope,type MultipartWork} from './multipart-orchestrator.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';

const fail=():never=>{throw Error('MULTIPART_READBACK_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
export type MultipartReadbackEvidence={scope:MultipartScope;sessionId:string;transferAttemptId:string;destinationId:string;mode:MultipartWork['mode'];fingerprint:string;objectId:string;generation:string;bytes:number;sha256:string;expiresAt:number};
// Internal candidate: a read-only fact, NOT a commit receipt or permission to release.
// The resolver must be composed from the same trusted physical manifest as the
// repository. No public endpoint, provider write, marker or automatic retry.
export function createMultipartReadback(repo:Pick<MultipartRepository,'status'>,resolve:(destinationId:string,mode:MultipartWork['mode'],fingerprint:string)=>Pick<PrivateObjectStore,'destinationId'|'reader'>|undefined,now=Date.now){
 return async (input:MultipartScope,sessionId:string,signal:AbortSignal):Promise<MultipartReadbackEvidence>=>{
  try{
   const scope=validateMultipartScope(input);
   if(!id(sessionId)||signal.aborted)return fail();
   const live=(expiresAt:number)=>{const time=now();if(signal.aborted||!Number.isFinite(time)||time>=expiresAt)return fail();};
   async function status(){
    const w=parseMultipartWork(await repo.status({...scope},sessionId));
    if(w.action!=='status'||w.target.sessionId!==sessionId||!w.finished||w.providerId===null||w.progress.state!=='finalize_pending'||w.progress.confirmedParts!==w.target.partCount||w.progress.confirmedBytes!==w.target.bytes||w.progress.pendingPart!==null||w.target.bytes>MAX_STAGED_BYTES)return fail();
    live(w.target.expiresAt);
    return {...w,providerId:w.providerId};
   }
   const first=await status(),t=first.target;
   const store=resolve(t.destinationId,first.mode,first.fingerprint);
   if(!store||store.destinationId!==t.destinationId)return fail();
   const hash=createHash('sha256');let bytes=0;
   live(t.expiresAt);
   for await(const chunk of store.reader({objectId:t.objectId,generation:first.providerId}).read(t.objectId,t.bytes,signal)){
    live(t.expiresAt);
    if(!(chunk instanceof Uint8Array)||chunk.byteLength>t.bytes-bytes)return fail();
    hash.update(chunk);bytes+=chunk.byteLength;
   }
   live(t.expiresAt);
   if(bytes!==t.bytes||!timingSafeEqual(hash.digest(),Buffer.from(t.sha256,'hex')))return fail();
   // Both snapshots are parsed into the same deterministic canonical shape.
   // A second authorized status is advisory only: future SQL must still lock
   // and check the same scope, generation, revisions and cleanup exclusion.
   const current=await status();
   if(JSON.stringify(first)!==JSON.stringify(current))return fail();
   live(t.expiresAt);
   return {scope,sessionId,transferAttemptId:first.transferAttemptId,destinationId:t.destinationId,mode:first.mode,fingerprint:first.fingerprint,objectId:t.objectId,generation:first.providerId,bytes,sha256:t.sha256,expiresAt:t.expiresAt};
  }catch{return fail();}
 };
}
