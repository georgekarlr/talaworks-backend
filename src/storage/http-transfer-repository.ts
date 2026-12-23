// Candidate only, not wired to the API or a live SQL migration.
// Each named RPC must atomically authorize the machine + user, bind the runtime
// manifest, execute the private operation and commit. No transaction spanning HTTP.
import type {createAttachmentMachineClient} from './attachment-http-identity.ts';
import {reservationProjection,type ReserveInput,type VerifiedActor,type ReservationProjection} from './transfer-repository.ts';
import {claimProjection,receipt} from './transfer-projections.ts';
import {parseDownloadTarget,type DownloadTarget} from './attachment-download.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import type {TransferRepository,TransferClaim,AttachmentReceipt} from './attachment-transfer.ts';
import type {ObjectGeneration} from './private-object-store.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import {isAttachmentMime} from './attachment-formats.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const digest=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const revision=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>0&&x<2147483647;
const byteCount=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>0&&x<=MAX_STAGED_BYTES;
const fail=():never=>{throw Error('ATTACHMENT_REPOSITORY_UNAVAILABLE');};
type Client=Pick<ReturnType<typeof createAttachmentMachineClient>,'transfer'>;
export function createHttpTransferRepository(client:Client,verifyActor:()=>Promise<VerifiedActor>,submissionId:string,manifest:readonly RuntimeDestination[]){
 if(!id(submissionId)||!Array.isArray(manifest)||manifest.length<1||manifest.length>32)return fail();
 const bound=manifest.map(x=>{
  if(!x||!id(x.destinationId)||!['talaworks_managed','byos'].includes(x.mode)||!digest(x.fingerprint))return fail();
  return {destinationId:x.destinationId,mode:x.mode,fingerprint:x.fingerprint};
 });
 const destinations=new Set(bound.map(x=>x.destinationId));
 if(destinations.size!==bound.length)return fail();
 async function actorScope(){
  const actor=await verifyActor();
  if(!actor||!id(actor.principalId)||!id(actor.sessionId))return fail();
  return {p_actor:actor.principalId,p_session:actor.sessionId,p_submission:submissionId,p_manifest:bound};
 }
 function checkRef(p:TransferClaim,ref:ObjectGeneration){
  if(!p||!ref||!id(p.reservationId)||!id(p.attemptId)||!id(p.objectId)||!destinations.has(p.destinationId)||!revision(p.draftRevision)||!byteCount(p.expectedBytes)||!digest(p.expectedSha256)||!isAttachmentMime(p.expectedMime)||ref.objectId!==p.objectId||typeof ref.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(ref.generation))return fail();
 }
 const repo:TransferRepository&{reserve:(b:ReserveInput)=>Promise<ReservationProjection>;downloadTarget:(attachmentId:string)=>Promise<DownloadTarget>}={
  async reserve(b){
   if(!b||!revision(b.expectedRevision)||!id(b.slotId)||!id(b.idempotencyKey)||!byteCount(b.bytes)||!isAttachmentMime(b.mime)||!digest(b.sha256))return fail();
   const result=reservationProjection(await client.transfer('reserve',{...await actorScope(),p_revision:b.expectedRevision,p_slot:b.slotId,p_key:b.idempotencyKey,p_bytes:b.bytes,p_mime:b.mime,p_sha256:b.sha256}),submissionId);
   if(result.slotId!==b.slotId||result.bytes!==b.bytes||result.mime!==b.mime)return fail();
   return result;
  },
  async claim(reservationId,expectedRevision){
   if(!id(reservationId)||!revision(expectedRevision))return fail();
   const claim=claimProjection(await client.transfer('claim',{...await actorScope(),p_res:reservationId,p_revision:expectedRevision}),reservationId,expectedRevision);
   if(!destinations.has(claim.destinationId))return fail();
   return claim;
  },
  async recordStored(p,ref){
   checkRef(p,ref);
   // Persist known generation even if the user's session was revoked after
   // upload. Future SQL wrapper must independently bind the exact claimed
   // attempt, submission, object and destination; cannot publish/commit.
   const result=await client.transfer('recordStored',{p_submission:submissionId,p_manifest:bound,p_destination:p.destinationId,p_res:p.reservationId,p_attempt:p.attemptId,p_object:ref.objectId,p_generation:ref.generation});
   if(result!==true)return fail();
  },
  async commitVerified(p,ref,e){
   checkRef(p,ref);
   if(!e||e.objectId!==p.objectId||e.bytes!==p.expectedBytes||e.sha256!==p.expectedSha256||e.mime!==p.expectedMime)return fail();
   const result=receipt(await client.transfer('commitVerified',{...await actorScope(),p_destination:p.destinationId,p_res:p.reservationId,p_attempt:p.attemptId,p_revision:p.draftRevision,p_object:ref.objectId,p_generation:ref.generation,p_bytes:e.bytes,p_sha256:e.sha256,p_mime:e.mime}),submissionId,p.draftRevision);
   if(result.bytes!==e.bytes||result.mime!==e.mime)return fail();
   return result;
  },
  async downloadTarget(attachmentId){
   if(!id(attachmentId))return fail();
   const result=parseDownloadTarget(await client.transfer('downloadTarget',{...await actorScope(),p_attachment:attachmentId}),submissionId,attachmentId);
   if(!destinations.has(result.destinationId))return fail();
   return result;
  },
 };
 return repo;
}
