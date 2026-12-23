import type {AttachmentMime} from './attachment-formats.ts';
import {createOwnedBodyBoundary,type OwnedBody} from './owned-binary-body.ts';
import {createHash} from 'node:crypto';
import {verifyStagedObject,MAX_STAGED_BYTES,type StagedReservation} from './staged-object-verifier.ts';
import type {PrivateObjectStore,ObjectGeneration} from './private-object-store.ts';
export type TransferClaim=StagedReservation&{reservationId:string;destinationId:string;draftRevision:number;attemptId:string};
export type AttachmentReceipt={attachmentId:string;submissionId:string;slotId:string;revision:number;bytes:number;mime:AttachmentMime};
export interface TransferRepository<R extends AttachmentReceipt=AttachmentReceipt> {
 // Each method is a separate committed transaction in verified actor context.
 // Claim must be single-use across processes. Never accept actor context from HTTP body.
 claim(reservationId:string,expectedRevision:number):Promise<TransferClaim>;
 recordStored(claim:TransferClaim,ref:ObjectGeneration):Promise<void>;
 commitVerified(claim:TransferClaim,ref:ObjectGeneration,evidence:{objectId:string;bytes:number;sha256:string;mime:string}):Promise<R>;
}
export class TransferUnavailable extends Error{
 constructor(){super('ATTACHMENT_TRANSFER_UNCONFIRMED');}
}
// Separate single-transfer ownership domain.
export type OwnedTransferBody=OwnedBody;
const ownedBodies=createOwnedBodyBoundary(()=>{throw new TransferUnavailable();});
export const createTransferBodyCollector=ownedBodies.collector;
// Server-only, single-use handoff for the canonical runtime. Not a browser API.
export const consumeOwnedTransferBody=ownedBodies.consume;
type TransferInput={reservationId:string;expectedRevision:number;bytes:Uint8Array};
export type OwnedTransferInput={reservationId:string;expectedRevision:number;body:OwnedTransferBody};
type Store=PrivateObjectStore|((destinationId:string)=>PrivateObjectStore|undefined);
// Ordinary callers retain the defensive snapshot before any asynchronous
// claim. Only the internally allocated, sealed candidate body can skip it.
export async function transferAttachment<R extends AttachmentReceipt>(input:TransferInput,repo:TransferRepository<R>,storage:Store,signal=AbortSignal.timeout(45000)){
 try{
  const {reservationId,expectedRevision,bytes:source}=input;
  if(signal.aborted||!Number.isInteger(expectedRevision)||expectedRevision<1||source.byteLength<1||source.byteLength>MAX_STAGED_BYTES)throw new TransferUnavailable();
  return await transferSnapshot(reservationId,expectedRevision,Buffer.from(source),repo,storage,signal);
 }catch{throw new TransferUnavailable();}
}
export async function transferOwnedAttachment<R extends AttachmentReceipt>(input:OwnedTransferInput,repo:TransferRepository<R>,storage:Store,signal=AbortSignal.timeout(45000)){
 try{
  const {reservationId,expectedRevision,body}=input;
  const bytes=ownedBodies.consume(body);
  return await transferSnapshot(reservationId,expectedRevision,bytes,repo,storage,signal);
 }catch{throw new TransferUnavailable();}
}
// Internal orchestration only. Keep provider generation and integrity evidence
// bound to the authorized reservation. Unknown outcomes are never retried.
async function transferSnapshot<R extends AttachmentReceipt>(reservationId:string,expectedRevision:number,bytes:Buffer,repo:TransferRepository<R>,storage:Store,signal:AbortSignal){
 if(signal.aborted||!Number.isInteger(expectedRevision)||expectedRevision<1||bytes.length<1||bytes.length>MAX_STAGED_BYTES)throw new TransferUnavailable();
 const claim=await repo.claim(reservationId,expectedRevision);
 const store=typeof storage==='function'?storage(claim.destinationId):storage;
 if(!store)throw new TransferUnavailable();
 if(claim.reservationId!==reservationId||claim.draftRevision!==expectedRevision||claim.destinationId!==store.destinationId||claim.expectedBytes!==bytes.length||
  createHash('sha256').update(bytes).digest('hex')!==claim.expectedSha256||Date.now()>=claim.expiresAt||signal.aborted)throw new TransferUnavailable();
 const ref=await store.put(claim,bytes,signal);
 if(ref.objectId!==claim.objectId||!ref.generation)throw new TransferUnavailable();
 // Persist known generation before integrity verification, including after cancellation.
 await repo.recordStored(claim,ref);
 const evidence=await verifyStagedObject(claim,store.reader(ref),Date.now,signal);
 if(signal.aborted||Date.now()>=claim.expiresAt)throw new TransferUnavailable();
 return await repo.commitVerified(claim,ref,evidence);
}
