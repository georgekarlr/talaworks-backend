import {createHash,timingSafeEqual} from 'node:crypto';
import {isAttachmentMime,isOfficeMime,type AttachmentMime} from './attachment-formats.ts';
export const MAX_STAGED_BYTES=10*1024*1024;
export type StagedMime=AttachmentMime;
// Only trusted persisted reservation and immutable provider generation may supply these inputs.
export type StagedReservation={objectId:string;expectedBytes:number;expectedSha256:string;expectedMime:StagedMime;allowedMimeTypes:readonly StagedMime[];expiresAt:number};
export interface PrivateStagingReader {
 read(objectId:string,limit:number,signal:AbortSignal):AsyncIterable<Uint8Array>;
}
export interface ContentScanner {
 // Must structurally parse and independently identify format, reject malformed/encrypted/active
 // content and unsafe archive expansion, and perform malware checks. Unknown must fail closed.
 scan(bytes:Uint8Array,expectedMime:StagedMime,signal:AbortSignal):Promise<{status:'clean';mime:StagedMime}|{status:'rejected'|'unknown'}>;
}
export class StagedVerificationError extends Error{
 constructor(){super('STAGED_OBJECT_NOT_VERIFIED');}
}
function fail():never{throw new StagedVerificationError();}
function precheck(b:Buffer,mime:StagedMime):boolean{
 if(mime==='application/pdf')return b.length>=5&&b.subarray(0,5).equals(Buffer.from('%PDF-'));
 if(mime==='image/png')return b.length>=8&&b.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]));
 if(mime==='image/jpeg')return b.length>=3&&b[0]===255&&b[1]===216&&b[2]===255;
 if(mime==='image/webp')return b.length>=12&&b.subarray(0,4).toString('ascii')==='RIFF'&&b.subarray(8,12).toString('ascii')==='WEBP'&&b.readUInt32LE(4)===b.length-8;
 // A ZIP prefix is only preliminary evidence. The scanner MUST distinguish DOCX/XLSX/PPTX,
 // reject generic ZIP, macro-enabled or encrypted packages, external active content and zip bombs.
 if(isOfficeMime(mime))return b.length>=4&&b.subarray(0,4).equals(Buffer.from([80,75,3,4]));
 if(mime==='text/plain'||mime==='text/csv'){
  try{
   const text=new TextDecoder('utf-8',{fatal:true}).decode(b);
   return text.trim().length>0&&!/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(text);
  }catch{return false;}
 }
 return false;
}
// Verification evidence only, not a durable commit. Reader and scanner must honor cancellation;
// the adapter must pin immutable object generation and prevent post-scan replacement.
export async function verifyStagedObject(reservation:StagedReservation,reader:PrivateStagingReader,scanner:ContentScanner,now=Date.now,signal=AbortSignal.timeout(15000)){
 try{
  const {objectId,expectedBytes,expectedSha256,expectedMime,allowedMimeTypes,expiresAt}=reservation;
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(objectId)||!Number.isInteger(expectedBytes)||expectedBytes<1||expectedBytes>MAX_STAGED_BYTES||
   !/^[0-9a-f]{64}$/.test(expectedSha256)||!isAttachmentMime(expectedMime)||!allowedMimeTypes.includes(expectedMime)||!Number.isFinite(expiresAt)||expiresAt<=now()||signal.aborted)fail();
  const hash=createHash('sha256'),bytes=Buffer.alloc(expectedBytes);
  let length=0;
  for await(const chunk of reader.read(objectId,expectedBytes,signal)){
   if(signal.aborted||expiresAt<=now()||!(chunk instanceof Uint8Array)||chunk.byteLength>expectedBytes-length)fail();
   if(chunk.byteLength===0)continue;
   bytes.set(chunk,length);hash.update(bytes.subarray(length,length+chunk.byteLength));length+=chunk.byteLength;
  }
  if(length!==expectedBytes||signal.aborted||expiresAt<=now())fail();
  const digest=hash.digest();
  if(!timingSafeEqual(digest,Buffer.from(expectedSha256,'hex'))||!precheck(bytes,expectedMime))fail();
  const result=await scanner.scan(bytes,expectedMime,signal);
  if(result?.status!=='clean'||result.mime!==expectedMime||signal.aborted||expiresAt<=now())fail();
  return {objectId,bytes:length,sha256:digest.toString('hex'),mime:expectedMime};
 }catch{return fail();}
}
