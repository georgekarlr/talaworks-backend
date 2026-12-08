// Candidate only, not registered in the Worker runtime or live SQL.
import type {createAttachmentMachineClient} from './attachment-http-identity.ts';
import {parseOutputReservation,parseOutputReceipt,type OutputTransferRepository} from './output-transfer-repository.ts';
import {claimProjection} from './transfer-projections.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import type {TransferClaim} from './attachment-transfer.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const integer=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const generationValid=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const fail=():never=>{throw Error('OUTPUT_TRANSFER_UNAVAILABLE');};
type Client=Pick<ReturnType<typeof createAttachmentMachineClient>,'outputTransfer'>;
// One instance per attempt. Never expose an unacknowledged claim or retry a commit.
export function createHttpOutputTransferRepository(client:Client,verify:()=>Promise<VerifiedActor>,submissionId:string,draftId:string,manifest:readonly RuntimeDestination[]):OutputTransferRepository{
 if(!id(submissionId)||!id(draftId)||!Array.isArray(manifest)||manifest.length<1||manifest.length>32)return fail();
 const bound=manifest.map(x=>{
  if(!x||!id(x.destinationId)||!['talaworks_managed','byos'].includes(x.mode)||typeof x.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(x.fingerprint))return fail();
  return Object.freeze({destinationId:x.destinationId,mode:x.mode,fingerprint:x.fingerprint});
 });
 if(new Set(bound.map(x=>x.destinationId)).size!==bound.length)return fail();
 Object.freeze(bound);
 const scope={p_submission:submissionId,p_draft:draftId,p_manifest:bound};
 let actor:VerifiedActor|undefined;
 async function actorScope(){
  const current=await verify();
  if(!current||!id(current.principalId)||!id(current.sessionId)||actor&&(actor.principalId!==current.principalId||actor.sessionId!==current.sessionId))return fail();
  actor={principalId:current.principalId,sessionId:current.sessionId};
  return {...scope,p_actor:actor.principalId,p_session:actor.sessionId};
 }
 let claimed:{claim:TransferClaim;slotId:string}|undefined;
 let claimStarted=false,recording=false,storedGeneration:string|undefined,markerConfirmed=false,commitStarted=false;
 return {
  async reserve(b){
   if(!b||!integer(b.expectedRevision,1,2147483646)||!id(b.slotId)||!id(b.idempotencyKey)||!integer(b.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(b.mime)||typeof b.sha256!=='string'||!/^[a-f0-9]{64}$/.test(b.sha256)||Object.keys(b).sort().join(',')!=='bytes,expectedRevision,idempotencyKey,mime,sha256,slotId')return fail();
   const input={...b};
   const v=await client.outputTransfer('reserve',{...await actorScope(),p_revision:input.expectedRevision,p_slot:input.slotId,p_key:input.idempotencyKey,p_bytes:input.bytes,p_mime:input.mime,p_sha256:input.sha256});
   return parseOutputReservation(v,submissionId,draftId,input);
  },
  async claim(res,rev){
   if(!id(res)||!integer(rev,1,2147483646)||claimStarted)return fail();
   claimStarted=true;
   const raw=await client.outputTransfer('claim',{...await actorScope(),p_res:res,p_revision:rev});
   const p=claimProjection(raw,res,rev),v=raw as Record<string,unknown>;
   if(Object.keys(v).sort().join(',')!=='allowedMimeTypes,attemptId,destinationId,draftId,draftRevision,expectedBytes,expectedMime,expectedSha256,expiresAt,objectId,reservationId,slotId,submissionId'||v.submissionId!==submissionId||v.draftId!==draftId||!id(v.slotId)||!bound.some(x=>x.destinationId===p.destinationId))return fail();
   Object.freeze(p.allowedMimeTypes);Object.freeze(p);
   claimed={claim:p,slotId:v.slotId};
   return p;
  },
  async recordStored(p,ref){
   if(!claimed||p!==claimed.claim||!ref||recording||commitStarted||ref.objectId!==p.objectId||!generationValid(ref.generation)||storedGeneration!==undefined&&storedGeneration!==ref.generation)return fail();
   const generation=ref.generation;storedGeneration=generation;recording=true;
   try{
    // Evidence-only operation intentionally does not require a current user session.
    const v=await client.outputTransfer('recordStored',{...scope,p_destination:p.destinationId,p_res:p.reservationId,p_attempt:p.attemptId,p_object:p.objectId,p_generation:generation});
    if(v!==true)return fail();
    markerConfirmed=true;
   }finally{recording=false;}
  },
  async commitVerified(p,ref,e){
   if(!claimed||p!==claimed.claim||!ref||!e||recording||commitStarted||!markerConfirmed||!generationValid(ref.generation)||ref.generation!==storedGeneration||ref.objectId!==p.objectId||e.objectId!==p.objectId||e.bytes!==p.expectedBytes||e.sha256!==p.expectedSha256||e.mime!==p.expectedMime)return fail();
   const generation=ref.generation;commitStarted=true;
   const v=await client.outputTransfer('commitVerified',{...await actorScope(),p_destination:p.destinationId,p_res:p.reservationId,p_attempt:p.attemptId,p_revision:p.draftRevision,p_object:p.objectId,p_generation:generation,p_bytes:p.expectedBytes,p_sha256:p.expectedSha256,p_mime:p.expectedMime});
   const result=parseOutputReceipt(v,submissionId,draftId,p.draftRevision,p.expectedBytes);
   if(result.slotId!==claimed.slotId||result.mime!==p.expectedMime)return fail();
   return result;
  }
 };
}
