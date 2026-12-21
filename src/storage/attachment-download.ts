import {createHash} from 'node:crypto';
import type {PrivateObjectStore} from './private-object-store.ts';
import {isAttachmentMime,type AttachmentMime} from './attachment-formats.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
export type DownloadTarget={submissionId:string;attachmentId:string;destinationId:string;objectId:string;generation:string;bytes:number;sha256:string;mime:AttachmentMime};
export function parseDownloadTarget(value:unknown,submissionId:string,attachmentId:string):DownloadTarget{
 const p=value as Partial<DownloadTarget>|null;
 const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
 if(!p||p.submissionId!==submissionId||p.attachmentId!==attachmentId||!id(p.destinationId)||!id(p.objectId)||typeof p.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(p.generation)||typeof p.bytes!=='number'||!Number.isInteger(p.bytes)||p.bytes<1||p.bytes>MAX_STAGED_BYTES||typeof p.sha256!=='string'||!/^[a-f0-9]{64}$/.test(p.sha256)||!isAttachmentMime(p.mime))throw Error('ATTACHMENT_READ_UNAVAILABLE');
 return {submissionId,attachmentId,destinationId:p.destinationId,objectId:p.objectId,generation:p.generation,bytes:p.bytes,sha256:p.sha256,mime:p.mime};
}
// Both read paths pin the authorization before asynchronous provider work.
// Repository adapters validate the external identifiers against their request.
export function snapshotDownloadTarget(target:DownloadTarget){
 const {submissionId,attachmentId,destinationId,objectId,generation,bytes,sha256,mime}=target;
 if(![submissionId,attachmentId,destinationId,objectId].every(x=>typeof x==='string'&&x.length>0)||
  typeof generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(generation)||
  !Number.isSafeInteger(bytes)||bytes<1||bytes>MAX_STAGED_BYTES||
  typeof sha256!=='string'||!/^[a-f0-9]{64}$/.test(sha256)||!isAttachmentMime(mime))throw Error('ATTACHMENT_READ_UNAVAILABLE');
 return Object.freeze({submissionId,attachmentId,destinationId,objectId,generation,bytes,sha256,mime});
}
export function sameDownloadTarget(a:DownloadTarget,b:DownloadTarget){
 return a.submissionId===b.submissionId&&a.attachmentId===b.attachmentId&&a.destinationId===b.destinationId&&
  a.objectId===b.objectId&&a.generation===b.generation&&a.bytes===b.bytes&&a.sha256===b.sha256&&a.mime===b.mime;
}
// Do not stream unverified bytes to the browser. Recheck scope immediately before returning.
export async function readCommittedAttachment(target:()=>Promise<DownloadTarget>,resolve:(id:string)=>Pick<PrivateObjectStore,'destinationId'|'reader'>|undefined,signal:AbortSignal){
 let bytes:Buffer|undefined;
 try{
  if(signal.aborted)throw Error();
  const first=snapshotDownloadTarget(await target());
  if(signal.aborted)throw Error();
  const store=resolve(first.destinationId);
  if(!store||store.destinationId!==first.destinationId||signal.aborted)throw Error();
  bytes=Buffer.alloc(first.bytes);let offset=0;
  for await(const chunk of store.reader({objectId:first.objectId,generation:first.generation}).read(first.objectId,first.bytes,signal)){
   if(signal.aborted||!(chunk instanceof Uint8Array)||chunk.byteLength>bytes.length-offset)throw Error();
   bytes.set(chunk,offset);offset+=chunk.byteLength;
  }
  if(offset!==first.bytes||createHash('sha256').update(bytes).digest('hex')!==first.sha256||signal.aborted)throw Error();
  const current=await target();
  if(!sameDownloadTarget(first,current)||signal.aborted)throw Error();
  return {bytes,mime:first.mime};
 }catch{bytes?.fill(0);throw Error('ATTACHMENT_READ_UNAVAILABLE');}
}
