import {createHash} from 'node:crypto';
import {verifyStagedObject,MAX_STAGED_BYTES,type StagedReservation,type ContentScanner} from './staged-object-verifier.ts';
import type {PrivateObjectStore,ObjectGeneration} from './private-object-store.ts';
export type TransferClaim=StagedReservation&{reservationId:string;destinationId:string;draftRevision:number;attemptId:string};
export type AttachmentReceipt={attachmentId:string;submissionId:string;slotId:string;revision:number;bytes:number;mime:string};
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
// Internal orchestration only. No route, real repository implementation or scanner provisioned.
// Unknown write/commit outcomes keep capacity charged; no automatic retry or deletion.
export async function transferAttachment<R extends AttachmentReceipt>(input:{reservationId:string;expectedRevision:number;bytes:Uint8Array},repo:TransferRepository<R>,storage:PrivateObjectStore|((destinationId:string)=>PrivateObjectStore|undefined),scanner:ContentScanner,signal=AbortSignal.timeout(45000)){
 try{
  if(signal.aborted||!Number.isInteger(input.expectedRevision)||input.expectedRevision<1||input.bytes.byteLength<1||input.bytes.byteLength>MAX_STAGED_BYTES)throw new TransferUnavailable();
  const bytes=Buffer.from(input.bytes);
  const claim=await repo.claim(input.reservationId,input.expectedRevision);
  const store=typeof storage==='function'?storage(claim.destinationId):storage;
  if(!store)throw new TransferUnavailable();
  if(claim.reservationId!==input.reservationId||claim.draftRevision!==input.expectedRevision||claim.destinationId!==store.destinationId||claim.expectedBytes!==bytes.length||
   createHash('sha256').update(bytes).digest('hex')!==claim.expectedSha256||Date.now()>=claim.expiresAt||signal.aborted)throw new TransferUnavailable();
  const ref=await store.put(claim,bytes,signal);
  if(ref.objectId!==claim.objectId||!ref.generation)throw new TransferUnavailable();
  // Persist known provider generation before scanning, including after cancellation.
  await repo.recordStored(claim,ref);
  const evidence=await verifyStagedObject(claim,store.reader(ref),scanner,Date.now,signal);
  if(signal.aborted||Date.now()>=claim.expiresAt)throw new TransferUnavailable();
  return await repo.commitVerified(claim,ref,evidence);
 }catch{throw new TransferUnavailable();}
}
