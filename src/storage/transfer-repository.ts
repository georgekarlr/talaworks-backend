import {parseDownloadTarget,type DownloadTarget} from './attachment-download.ts';
import type {TransferClaim,TransferRepository,AttachmentReceipt} from './attachment-transfer.ts';
import type {ObjectGeneration} from './private-object-store.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import {isAttachmentMime,type AttachmentMime} from './attachment-formats.ts';
export type VerifiedActor={principalId:string;sessionId:string};
export type ReserveInput={expectedRevision:number;slotId:string;idempotencyKey:string;bytes:number;mime:AttachmentMime;sha256:string};
export type ReservationProjection={reservationId:string;submissionId:string;slotId:string;expiresAt:number;bytes:number;mime:AttachmentMime};
export interface TransactionConnection {
 query(sql:string,parameters?:readonly unknown[]):Promise<{rows:Record<string,unknown>[]}>;
 release(destroy?:boolean):void;
}
export interface TransferPool {connect():Promise<TransactionConnection>;}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const id=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
const integer=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const fail=():never=>{throw new Error('ATTACHMENT_REPOSITORY_UNAVAILABLE');};
function obj(x:unknown):Record<string,unknown>{if(!x||typeof x!=='object'||Array.isArray(x))return fail();return x as Record<string,unknown>;}
function reservation(x:unknown,submissionId:string):ReservationProjection{
 const p=obj(x);
 if(!id(p.reservationId)||p.submissionId!==submissionId||!id(p.slotId)||!integer(p.expiresAt,1,Number.MAX_SAFE_INTEGER)||!integer(p.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(p.mime))return fail();
 return {reservationId:p.reservationId,submissionId,slotId:p.slotId,expiresAt:p.expiresAt,bytes:p.bytes,mime:p.mime};
}
function claimProjection(x:unknown,reservationId:string,revision:number):TransferClaim{
 const p=obj(x);
 if(p.reservationId!==reservationId||p.draftRevision!==revision||!id(p.destinationId)||!id(p.objectId)||!id(p.attemptId)||!integer(p.expectedBytes,1,MAX_STAGED_BYTES)||typeof p.expectedSha256!=='string'||!/^[0-9a-f]{64}$/.test(p.expectedSha256)||!isAttachmentMime(p.expectedMime)||!Array.isArray(p.allowedMimeTypes)||p.allowedMimeTypes.length!==1||p.allowedMimeTypes[0]!==p.expectedMime||!integer(p.expiresAt,1,Number.MAX_SAFE_INTEGER))return fail();
 return {reservationId,draftRevision:revision,destinationId:p.destinationId,objectId:p.objectId,attemptId:p.attemptId,expectedBytes:p.expectedBytes,expectedSha256:p.expectedSha256,expectedMime:p.expectedMime,allowedMimeTypes:[p.expectedMime],expiresAt:p.expiresAt};
}
function receipt(x:unknown,submissionId:string,revision:number):AttachmentReceipt{
 const p=obj(x);
 if(p.submissionId!==submissionId||p.revision!==revision+1||!id(p.attachmentId)||!id(p.slotId)||!integer(p.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(p.mime))return fail();
 return {attachmentId:p.attachmentId,submissionId,slotId:p.slotId,revision:revision+1,bytes:p.bytes,mime:p.mime};
}
// A real pool must use a dedicated login whose only inherited operational role is
// tw_attachment_service. TLS verification and connection/statement deadlines are required.
export function createTransferRepository(pool:TransferPool,verifyActor:()=>Promise<VerifiedActor>,submissionId:string){
 if(!id(submissionId))return fail();
 const transaction=<T>(actorRequired:boolean,work:(c:TransactionConnection)=>Promise<T>)=>transferTransaction(pool,verifyActor,actorRequired,work);
 async function result(c:TransactionConnection,sql:string,parameters:readonly unknown[]){
  const r=await c.query(sql,parameters);if(r.rows.length!==1)return fail();return r.rows[0].value;
 }
 const repo:TransferRepository&{reserve:(b:ReserveInput)=>Promise<ReservationProjection>;downloadTarget:(attachmentId:string)=>Promise<DownloadTarget>}={
  downloadTarget:attachmentId=>transaction(true,async c=>parseDownloadTarget(await result(c,'SELECT tw_identity.service_attachment_read_target($1::uuid,$2::uuid) AS value',[submissionId,attachmentId]),submissionId,attachmentId)),
  reserve:b=>transaction(true,async c=>reservation(await result(c,'SELECT tw_identity.service_reserve_attachment($1::uuid,$2::integer,$3::uuid,$4::uuid,$5::bigint,$6::text,$7::text) AS value',[submissionId,b.expectedRevision,b.slotId,b.idempotencyKey,b.bytes,b.mime,b.sha256]),submissionId)),
  claim:(reservationId,revision)=>transaction(true,async c=>claimProjection(await result(c,'SELECT tw_identity.service_claim_attachment($1::uuid,$2::uuid,$3::integer) AS value',[submissionId,reservationId,revision]),reservationId,revision)),
  recordStored:(p:TransferClaim,ref:ObjectGeneration)=>transaction(false,async c=>{await c.query('SELECT tw_identity.record_attachment_stored($1::uuid,$2::uuid,$3::uuid,$4::text)',[p.reservationId,p.attemptId,ref.objectId,ref.generation]);}),
  commitVerified:(p,ref,e)=>transaction(true,async c=>receipt(await result(c,'SELECT tw_identity.commit_verified_attachment($1::uuid,$2::uuid,$3::integer,$4::uuid,$5::text,$6::bigint,$7::text,$8::text) AS value',[p.reservationId,p.attemptId,p.draftRevision,ref.objectId,ref.generation,e.bytes,e.sha256,e.mime]),submissionId,p.draftRevision)),
 };
 return repo;
}

export async function transferTransaction<T>(pool:TransferPool,verifyActor:()=>Promise<VerifiedActor>,actorRequired:boolean,work:(c:TransactionConnection)=>Promise<T>):Promise<T>{
  const actor=actorRequired?await verifyActor():null;
  if(actorRequired&&(!actor||!id(actor.principalId)||!id(actor.sessionId)))return fail();
  const c=await pool.connect();let destroy=false;
  try{
   await c.query('BEGIN');
   await c.query('SET LOCAL ROLE tw_attachment_service');
   await c.query("SET LOCAL statement_timeout = '10s'");
   await c.query("SET LOCAL lock_timeout = '5s'");
   // Verified server binding only. Local transaction settings never persist across pool reuse.
   await c.query("SELECT set_config('request.jwt.claims', $1, true), set_config('request.jwt.claim.sub', $2, true)",[JSON.stringify(actor?{sub:actor.principalId,session_id:actor.sessionId,is_anonymous:false}:{}),actor?.principalId??'']);
   const result=await work(c);
   await c.query('COMMIT');return result;
  }catch(e){destroy=true;try{await c.query('ROLLBACK');}catch{}throw e;}
  finally{c.release(destroy);}
 }
