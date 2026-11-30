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
// Do not stream unverified bytes to the browser. Recheck scope immediately before returning.
export async function readCommittedAttachment(target:()=>Promise<DownloadTarget>,resolve:(id:string)=>PrivateObjectStore|undefined,signal:AbortSignal){
 try{
  if(signal.aborted)throw Error();
  const first=await target(),store=resolve(first.destinationId);
  if(!store||store.destinationId!==first.destinationId||signal.aborted)throw Error();
  const bytes=Buffer.alloc(first.bytes);let offset=0;
  for await(const chunk of store.reader({objectId:first.objectId,generation:first.generation}).read(first.objectId,first.bytes,signal)){
   if(signal.aborted||chunk.byteLength>bytes.length-offset)throw Error();
   bytes.set(chunk,offset);offset+=chunk.byteLength;
  }
  if(offset!==first.bytes||createHash('sha256').update(bytes).digest('hex')!==first.sha256||signal.aborted)throw Error();
  const current=await target();
  if(JSON.stringify(current)!==JSON.stringify(first)||signal.aborted)throw Error();
  return {bytes,mime:first.mime};
 }catch{throw Error('ATTACHMENT_READ_UNAVAILABLE');}
}
