import {validateMultipartScope,type MultipartScope} from './multipart-orchestrator.ts';
import {createMultipartReadback,type MultipartReadbackEvidence} from './multipart-readback.ts';
import {createMultipartRepository} from './multipart-repository.ts';
import {transferTransaction} from './transfer-transaction.ts';
import type {TransferPool,VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import {isAttachmentMime,type AttachmentMime} from './attachment-formats.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';

const fail=():never=>{throw Error('MULTIPART_COMMIT_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const integer=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
export type MultipartCommitReceipt={attachmentId:string;submissionId:string;slotId:string;revision:number;bytes:number;mime:AttachmentMime;draftId?:string};
export type MultipartReadBinding=RuntimeDestination&{store:Pick<PrivateObjectStore,'destinationId'|'reader'>};
function sameScope(a:MultipartScope,b:MultipartScope){return a.submissionId===b.submissionId&&a.draftId===b.draftId&&a.reservationId===b.reservationId&&a.caseRevision===b.caseRevision&&a.revision===b.revision;}
export function multipartCommitReceipt(raw:unknown,s:MultipartScope,bytes?:number):MultipartCommitReceipt{
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const r=raw as Record<string,unknown>;
 if(Object.keys(r).sort().join(',')!==(s.draftId===null?'attachmentId,bytes,mime,revision,slotId,submissionId':'attachmentId,bytes,draftId,mime,revision,slotId,submissionId')||!id(r.attachmentId)||!id(r.slotId)||r.submissionId!==s.submissionId||r.revision!==s.revision+1||!integer(r.bytes,5000001,MAX_STAGED_BYTES)||bytes!==undefined&&r.bytes!==bytes||!isAttachmentMime(r.mime)||s.draftId!==null&&r.draftId!==s.draftId)return fail();
 return {attachmentId:r.attachmentId,submissionId:s.submissionId,slotId:r.slotId,revision:s.revision+1,bytes:r.bytes,mime:r.mime,...(s.draftId===null?{}:{draftId:s.draftId})};
}
// Internal service only. No route or runtime registration. One service instance
// pins the verified actor/session across lookup, both status reads and commit.
// Store binding is trusted server configuration; never populated from a client.
export function createMultipartCommitService(pool:TransferPool,verify:()=>Promise<VerifiedActor>,bindings:readonly MultipartReadBinding[],now=Date.now){
 if(!bindings.length||bindings.length>32||new Set(bindings.map(b=>b.destinationId)).size!==bindings.length)return fail();
 const bound=bindings.map(b=>{
  if(!id(b.destinationId)||!hash(b.fingerprint)||!(b.mode==='byos'||b.mode==='talaworks_managed')||b.store.destinationId!==b.destinationId)return fail();
  return {destinationId:b.destinationId,mode:b.mode,fingerprint:b.fingerprint,store:b.store};
 });
 const manifest=bound.map(({destinationId,mode,fingerprint})=>({destinationId,mode,fingerprint}));
 let actor:VerifiedActor|undefined;
 async function verified(){
  const a=await verify();if(!id(a?.principalId)||!id(a?.sessionId)||actor&&(actor.principalId!==a.principalId||actor.sessionId!==a.sessionId))return fail();
  actor={principalId:a.principalId,sessionId:a.sessionId};return {...actor};
 }
 const repo=createMultipartRepository(pool,verified,manifest);
 const readback=createMultipartReadback(repo,(destinationId,mode,fingerprint)=>bound.find(b=>b.destinationId===destinationId&&b.mode===mode&&b.fingerprint===fingerprint)?.store,now);
 function args(s:MultipartScope,sessionId:string){return [s.submissionId,s.draftId,s.reservationId,s.caseRevision,s.revision,sessionId];}
 function live(signal:AbortSignal,expiresAt?:number){const t=now();if(signal.aborted||!Number.isFinite(t)||expiresAt!==undefined&&t>=expiresAt)return fail();}
 async function lookup(s:MultipartScope,sessionId:string,signal:AbortSignal){
  return transferTransaction(pool,verified,true,async c=>{
   live(signal);
   const r=await c.query('SELECT tw_identity.service_multipart_lookup_commit($1::uuid,$2::uuid,$3::uuid,$4::integer,$5::integer,$6::uuid) AS value',args(s,sessionId));
   if(r.rows.length!==1)return fail();const v=r.rows[0].value;
   return v===null?null:multipartCommitReceipt(v,s);
  },manifest);
 }
 async function commit(s:MultipartScope,sessionId:string,e:MultipartReadbackEvidence,signal:AbortSignal){
  if(!sameScope(s,e.scope)||e.sessionId!==sessionId||!id(e.transferAttemptId)||!id(e.objectId)||!id(e.destinationId)||!hash(e.sha256)||!hash(e.fingerprint)||!integer(e.bytes,5000001,MAX_STAGED_BYTES)||!integer(e.expiresAt,1,Number.MAX_SAFE_INTEGER)||typeof e.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(e.generation)||!manifest.some(b=>b.destinationId===e.destinationId&&b.mode===e.mode&&b.fingerprint===e.fingerprint))return fail();
  live(signal,e.expiresAt);
  return transferTransaction(pool,verified,true,async c=>{
   live(signal,e.expiresAt);
   const r=await c.query('SELECT tw_identity.service_multipart_commit_verified($1::uuid,$2::uuid,$3::uuid,$4::integer,$5::integer,$6::uuid,$7::uuid,$8::uuid,$9::uuid,$10::text,$11::text,$12::text,$13::bigint,$14::text,$15::bigint) AS value',[...args(s,sessionId),e.transferAttemptId,e.objectId,e.destinationId,e.fingerprint,e.mode,e.generation,e.bytes,e.sha256,e.expiresAt]);
   if(r.rows.length!==1)return fail();return multipartCommitReceipt(r.rows[0].value,s,e.bytes);
  },manifest);
 }
 return async(input:MultipartScope,sessionId:string,signal:AbortSignal):Promise<MultipartCommitReceipt>=>{
  try{
   const s=validateMultipartScope(input);if(!id(sessionId))return fail();live(signal);
   // Explicit retry after lost response starts with read-only canonical lookup;
   // a confirmed receipt never causes another provider read or database mutation.
   const prior=await lookup(s,sessionId,signal);if(prior)return prior;
   live(signal);
   const e=await readback(s,sessionId,signal);
   live(signal,e.expiresAt);
   // No automatic retry, including an unknown COMMIT outcome. A later explicit
   // call uses lookup, with current authorization; stale scope must refresh.
   return await commit(s,sessionId,e,signal);
  }catch{return fail();}
 };
}
