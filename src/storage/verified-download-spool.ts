import {createHash,timingSafeEqual} from 'node:crypto';
import {mkdtemp,open,unlink,rmdir,rm,type FileHandle} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import type {DownloadTarget} from './attachment-download.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';

const BLOCK_BYTES=64*1024;
const fail=():never=>{throw Error('ATTACHMENT_READ_UNAVAILABLE');};
const equalTarget=(a:DownloadTarget,b:DownloadTarget)=>a.submissionId===b.submissionId&&a.attachmentId===b.attachmentId&&a.destinationId===b.destinationId&&a.objectId===b.objectId&&a.generation===b.generation&&a.bytes===b.bytes&&a.sha256===b.sha256&&a.mime===b.mime;
function live(signal:AbortSignal){if(signal.aborted)return fail();}
async function writeExact(file:FileHandle,data:Buffer,position:number,signal:AbortSignal){
 let written=0;
 while(written<data.length){
  live(signal);
  const r=await file.write(data,written,data.length-written,position+written);
  if(r.bytesWritten<1||r.bytesWritten>data.length-written)return fail();
  written+=r.bytesWritten;
 }
}
async function* readExact(file:FileHandle,length:number,signal:AbortSignal){
 let offset=0;
 while(offset<length){
  live(signal);
  const data=Buffer.alloc(Math.min(BLOCK_BYTES,length-offset));
  const r=await file.read(data,0,data.length,offset);
  if(r.bytesRead<1||r.bytesRead>data.length)return fail();
  offset+=r.bytesRead;
  live(signal);
  yield data.subarray(0,r.bytesRead);
 }
 live(signal);
}
export type VerifiedDownload={length:number;mime:DownloadTarget['mime'];chunks:AsyncIterable<Uint8Array>};
// The verified file is never accessible by path once opened. Requires a POSIX
// local temporary volume. No provider bytes reach the consumer until the full
// length/hash and second authorization have succeeded. The consumer must finish
// reading inside this callback; the descriptor closes on every exit.
// Retain the existing transport cap until all storage/SQL/browser limits change.
export async function withVerifiedDownload<T>(target:()=>Promise<DownloadTarget>,resolve:(id:string)=>PrivateObjectStore|undefined,signal:AbortSignal,consume:(download:VerifiedDownload)=>Promise<T>):Promise<T>{
 let directory:string|undefined,file:FileHandle|undefined;
 try{
  live(signal);
  const first=Object.freeze({...await target()});
  if(!Number.isSafeInteger(first.bytes)||first.bytes<1||first.bytes>MAX_STAGED_BYTES||typeof first.sha256!=='string'||!/^[a-f0-9]{64}$/.test(first.sha256)||!isAttachmentMime(first.mime))return fail();
  const store=resolve(first.destinationId);
  if(!store||store.destinationId!==first.destinationId)return fail();
  live(signal);
  directory=await mkdtemp(join(tmpdir(),'tw-verified-'));
  const path=join(directory,'payload');
  file=await open(path,'wx+',0o600);
  await unlink(path);
  await rmdir(directory);
  directory=undefined;
  const hash=createHash('sha256');let offset=0;
  for await(const chunk of store.reader({objectId:first.objectId,generation:first.generation}).read(first.objectId,first.bytes,signal)){
   live(signal);
   if(!(chunk instanceof Uint8Array)||chunk.byteLength>first.bytes-offset)return fail();
   for(let i=0;i<chunk.byteLength;i+=BLOCK_BYTES){
    const block=Buffer.from(chunk.subarray(i,i+BLOCK_BYTES));
    await writeExact(file,block,offset,signal);
    hash.update(block);offset+=block.length;
   }
  }
  live(signal);
  if(offset!==first.bytes||!timingSafeEqual(hash.digest(),Buffer.from(first.sha256,'hex'))||(await file.stat()).size!==first.bytes)return fail();
  const current=await target();
  if(!equalTarget(first,current))return fail();
  live(signal);
  return await consume({length:first.bytes,mime:first.mime,chunks:readExact(file,first.bytes,signal)});
 }catch{return fail();}
 finally{
  try{if(file)await file.close();}
  finally{if(directory)await rm(directory,{recursive:true,force:true});}
 }
}
