import {createHash,timingSafeEqual} from 'node:crypto';
import {isAttachmentMime,type AttachmentMime} from './attachment-formats.ts';
// Temporary transport bound, independent of the creator's configured policy.
export const MAX_STAGED_BYTES=10*1024*1024;
export type StagedMime=AttachmentMime;
export type StagedReservation={objectId:string;expectedBytes:number;expectedSha256:string;expectedMime:StagedMime;allowedMimeTypes:readonly StagedMime[];expiresAt:number};
export interface PrivateStagingReader {
 read(objectId:string,limit:number,signal:AbortSignal):AsyncIterable<Uint8Array>;
}
export class StagedVerificationError extends Error{
 constructor(){super('STAGED_OBJECT_NOT_VERIFIED');}
}
function fail():never{throw new StagedVerificationError();}
// Integrity of the exact immutable stored generation only. MIME is declared policy metadata,
// not an independently detected format. No parsing, execution or malware safety assertion.
export async function verifyStagedObject(reservation:StagedReservation,reader:PrivateStagingReader,now=Date.now,signal=AbortSignal.timeout(15000)){
 try{
  const {objectId,expectedBytes,expectedSha256,expectedMime,allowedMimeTypes,expiresAt}=reservation;
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(objectId)||!Number.isSafeInteger(expectedBytes)||expectedBytes<1||expectedBytes>MAX_STAGED_BYTES||
   !/^[0-9a-f]{64}$/.test(expectedSha256)||!isAttachmentMime(expectedMime)||!allowedMimeTypes.includes(expectedMime)||!Number.isFinite(expiresAt)||expiresAt<=now()||signal.aborted)fail();
  const hash=createHash('sha256');let length=0;
  for await(const chunk of reader.read(objectId,expectedBytes,signal)){
   if(signal.aborted||expiresAt<=now()||!(chunk instanceof Uint8Array)||chunk.byteLength>expectedBytes-length)fail();
   hash.update(chunk);length+=chunk.byteLength;
  }
  if(length!==expectedBytes||signal.aborted||expiresAt<=now())fail();
  const digest=hash.digest();
  if(!timingSafeEqual(digest,Buffer.from(expectedSha256,'hex')))fail();
  return {objectId,bytes:length,sha256:digest.toString('hex'),mime:expectedMime};
 }catch{return fail();}
}
