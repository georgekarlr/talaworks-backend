import {createHash,timingSafeEqual} from 'node:crypto';
export const MAX_STAGED_BYTES=10*1024*1024;
export type StagedMime='application/pdf'|'image/png'|'image/jpeg';
// The caller must obtain this record from an atomic, current, server-authorized reservation.
// Never build it directly from a browser upload request.
export type StagedReservation={objectId:string;expectedBytes:number;expectedSha256:string;allowedMimeTypes:readonly StagedMime[];expiresAt:number};
export interface PrivateStagingReader {
 // Implementations must retrieve only the exact immutable staged object, not a URL supplied by users.
 read(objectId:string,limit:number,signal:AbortSignal):AsyncIterable<Uint8Array>;
}
export interface ContentScanner {
 // Scanner must fully parse supported format and perform malware checks; errors/unknown results fail closed.
 scan(bytes:Uint8Array,mime:StagedMime,signal:AbortSignal):Promise<'clean'|'rejected'|'unknown'>;
}
export class StagedVerificationError extends Error{
 constructor(){super('STAGED_OBJECT_NOT_VERIFIED');}
}
function fail():never{throw new StagedVerificationError();}
function detect(b:Buffer):StagedMime|null{
 if(b.length>=5&&b.subarray(0,5).equals(Buffer.from('%PDF-')))return 'application/pdf';
 if(b.length>=8&&b.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10])))return 'image/png';
 if(b.length>=3&&b[0]===255&&b[1]===216&&b[2]===255)return 'image/jpeg';
 return null;
}
// Candidate isolated verifier: success is evidence only, never a durable commit or a signed download.
export async function verifyStagedObject(reservation:StagedReservation,reader:PrivateStagingReader,scanner:ContentScanner,now=Date.now,signal=AbortSignal.timeout(15000)){
 try{
  const {objectId,expectedBytes,expectedSha256,allowedMimeTypes,expiresAt}=reservation;
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(objectId)||!Number.isInteger(expectedBytes)||expectedBytes<1||expectedBytes>MAX_STAGED_BYTES||
   !/^[0-9a-f]{64}$/.test(expectedSha256)||!Number.isFinite(expiresAt)||expiresAt<=now()||!allowedMimeTypes.length||signal.aborted)fail();
  const hash=createHash('sha256'),bytes=Buffer.alloc(expectedBytes);
  let length=0;
  for await(const chunk of reader.read(objectId,expectedBytes,signal)){
   if(signal.aborted||expiresAt<=now()||!(chunk instanceof Uint8Array)||chunk.byteLength>expectedBytes-length)fail();
   if(chunk.byteLength===0)continue;
   bytes.set(chunk,length);hash.update(bytes.subarray(length,length+chunk.byteLength));length+=chunk.byteLength;
  }
  if(length!==expectedBytes||signal.aborted||expiresAt<=now())fail();
  const digest=hash.digest();
  if(!timingSafeEqual(digest,Buffer.from(expectedSha256,'hex')))fail();
  const mime=detect(bytes);
  if(!mime||!allowedMimeTypes.includes(mime))fail();
  if(await scanner.scan(bytes,mime,signal)!=='clean'||signal.aborted||expiresAt<=now())fail();
  return {objectId,bytes:length,sha256:digest.toString('hex'),mime};
 }catch{ return fail(); }
}
