import {transferTransaction} from './transfer-transaction.ts';
import {claimProjection,receipt} from './transfer-projections.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import type {TransferClaim,AttachmentReceipt,TransferRepository} from './attachment-transfer.ts';
import type {TransferPool,TransactionConnection,VerifiedActor,ReserveInput} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
export type OutputReceipt=AttachmentReceipt&{draftId:string};
export type OutputReservation={reservationId:string;submissionId:string;draftId:string;slotId:string;bytes:number;mime:ReserveInput['mime'];expiresAt:number};
export type OutputTransferRepository=TransferRepository<OutputReceipt>&{reserve(input:ReserveInput):Promise<OutputReservation>};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const integer=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const generationValid=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const fail=():never=>{throw Error('OUTPUT_TRANSFER_UNAVAILABLE');};
export function parseOutputReservation(v:unknown,submissionId:string,draftId:string,input:ReserveInput):OutputReservation{
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 const p=v as Record<string,unknown>;
 if(!id(p.reservationId)||p.submissionId!==submissionId||p.draftId!==draftId||p.slotId!==input.slotId||p.bytes!==input.bytes||p.mime!==input.mime||!integer(p.expiresAt,1,Number.MAX_SAFE_INTEGER)||Object.keys(p).sort().join(',')!=='bytes,draftId,expiresAt,mime,reservationId,slotId,submissionId')return fail();
 return {reservationId:p.reservationId,submissionId,draftId,slotId:input.slotId,bytes:input.bytes,mime:input.mime,expiresAt:p.expiresAt};
}
export function parseOutputReceipt(v:unknown,submissionId:string,draftId:string,expectedRevision:number,expectedBytes:number):OutputReceipt{
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 const p=v as Record<string,unknown>;
 if(Object.keys(p).sort().join(',')!=='attachmentId,bytes,draftId,mime,revision,slotId,submissionId'||p.draftId!==draftId)return fail();
 const result=receipt(p,submissionId,expectedRevision);
 if(result.bytes!==expectedBytes)return fail();
 return {...result,draftId};
}
// Restricted wrapper candidate; no live migration or HTTP registration in this increment.
// One repository instance per transfer attempt. A new attempt must be authorized
// by the database, not automatically retried after an uncertain write.
export function createOutputTransferRepository(pool:TransferPool,verify:()=>Promise<VerifiedActor>,submissionId:string,draftId:string,manifest:readonly RuntimeDestination[]):OutputTransferRepository{
 if(!id(submissionId)||!id(draftId)||manifest.length===0)return fail();
 const bound=manifest.map(v=>({...v}));
 let actor:VerifiedActor|undefined;
 const boundVerify=async()=>{
  const current=await verify();
  if(!current||!id(current.principalId)||!id(current.sessionId))return fail();
  if(actor&&(actor.principalId!==current.principalId||actor.sessionId!==current.sessionId))return fail();
  actor={principalId:current.principalId,sessionId:current.sessionId};
  return actor;
 };
 const tx=<T>(requireActor:boolean,work:(c:TransactionConnection)=>Promise<T>)=>transferTransaction(pool,boundVerify,requireActor,work,bound);
 async function row(c:TransactionConnection,sql:string,args:readonly unknown[]){
  const r=await c.query(sql,args);const v=r.rows[0]?.value;
  if(r.rows.length!==1||!v||typeof v!=='object'||Array.isArray(v))return fail();
  return v as Record<string,unknown>;
 }
 let claimed:{claim:TransferClaim;slotId:string}|undefined;
 let claimStarted=false,recording=false,storedGeneration:string|undefined,markerConfirmed=false,commitStarted=false;
 return {
  async reserve(b){
   if(!b||!integer(b.expectedRevision,1,2147483646)||!id(b.slotId)||!id(b.idempotencyKey)||!integer(b.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(b.mime)||typeof b.sha256!=='string'||!/^[a-f0-9]{64}$/.test(b.sha256)||Object.keys(b).sort().join(',')!=='bytes,expectedRevision,idempotencyKey,mime,sha256,slotId')return fail();
   const input={...b};
   return tx(true,async c=>{
    const v=await row(c,'SELECT tw_identity.service_reserve_output_attachment($1::uuid,$2::uuid,$3::integer,$4::uuid,$5::uuid,$6::bigint,$7::text,$8::text) AS value',[submissionId,draftId,input.expectedRevision,input.slotId,input.idempotencyKey,input.bytes,input.mime,input.sha256]);
    return parseOutputReservation(v,submissionId,draftId,input);
   });
  },
  async claim(res,rev){
   if(!id(res)||!integer(rev,1,2147483646)||claimStarted)return fail();
   claimStarted=true;
   const result=await tx(true,async c=>{
    const v=await row(c,'SELECT tw_identity.service_claim_output_attachment($1::uuid,$2::uuid,$3::uuid,$4::integer) AS value',[submissionId,draftId,res,rev]);
    const p=claimProjection(v,res,rev);
    if(Object.keys(v).sort().join(',')!=='allowedMimeTypes,attemptId,destinationId,draftId,draftRevision,expectedBytes,expectedMime,expectedSha256,expiresAt,objectId,reservationId,slotId,submissionId'||v.submissionId!==submissionId||v.draftId!==draftId||!id(v.slotId)||!bound.some(x=>x.destinationId===p.destinationId))return fail();
    Object.freeze(p.allowedMimeTypes);Object.freeze(p);
    return {claim:p,slotId:v.slotId};
   });
   // Do not expose a usable claim until the database commit is acknowledged.
   claimed=result;
   return result.claim;
  },
  async recordStored(p,ref){
   if(!claimed||p!==claimed.claim||recording||commitStarted||ref.objectId!==p.objectId||!generationValid(ref.generation)||storedGeneration!==undefined&&storedGeneration!==ref.generation)return fail();
   // Pin the first known generation even if recording its marker is uncertain.
   const generation=ref.generation;storedGeneration=generation;recording=true;
   try{
    await tx(false,async c=>{await c.query('SELECT tw_identity.service_record_output_stored($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text)',[submissionId,draftId,p.reservationId,p.attemptId,p.objectId,generation]);});
    markerConfirmed=true;
   }finally{recording=false;}
  },
  async commitVerified(p,ref,e){
   if(!claimed||p!==claimed.claim||recording||commitStarted||!markerConfirmed||!generationValid(ref.generation)||ref.generation!==storedGeneration||ref.objectId!==p.objectId||e.objectId!==p.objectId||e.bytes!==p.expectedBytes||e.sha256!==p.expectedSha256||e.mime!==p.expectedMime)return fail();
   const generation=ref.generation;commitStarted=true;
   const expectedSlot=claimed.slotId;
   return tx(true,async c=>{
    const v=await row(c,'SELECT tw_identity.service_commit_verified_output($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::integer,$6::uuid,$7::text,$8::bigint,$9::text,$10::text) AS value',[submissionId,draftId,p.reservationId,p.attemptId,p.draftRevision,p.objectId,generation,p.expectedBytes,p.expectedSha256,p.expectedMime]);
    const result=parseOutputReceipt(v,submissionId,draftId,p.draftRevision,p.expectedBytes);
    if(result.slotId!==expectedSlot||result.mime!==p.expectedMime)return fail();
    return result;
   });
  }
 };
}
