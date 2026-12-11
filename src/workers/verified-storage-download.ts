// Inactive Fetch response adapter. Only a previously verified download
// may be handed off; no provider IDs, filenames or upstream headers.
import {readCommittedAttachment,type DownloadTarget} from '../storage/attachment-download.ts';
import type {PrivateObjectStore} from '../storage/private-object-store.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {ApiError} from '../http/gateway.ts';
type Reader=Pick<PrivateObjectStore,'destinationId'|'reader'>;
export async function verifiedStorageDownload(target:()=>Promise<DownloadTarget>,resolve:(id:string)=>Reader|undefined,signal:AbortSignal){
 try{
  const result=await readCommittedAttachment(target,id=>{
   const reader=resolve(id);
   if(!reader||reader.destinationId!==id)return undefined;
   return {destinationId:id,reader:ref=>reader.reader(ref),put:async()=>{throw Error('READ_ONLY_STORAGE');}};
  },signal);
  if(signal.aborted||result.bytes.byteLength<1||result.bytes.byteLength>MAX_STAGED_BYTES)throw Error();
  return new Response(new Uint8Array(result.bytes),{status:200,headers:{
   'content-type':'application/octet-stream','content-length':String(result.bytes.byteLength),
   'content-disposition':'attachment','cache-control':'private, no-store',
   'x-content-type-options':'nosniff','content-security-policy':"default-src 'none'; sandbox"
  }});
 }catch{throw new ApiError(403,'ATTACHMENT_READ_UNAVAILABLE');}
}
