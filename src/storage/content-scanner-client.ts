import {createHash} from 'node:crypto';
import {isAttachmentMime} from './attachment-formats.ts';
import {MAX_STAGED_BYTES,type StagedMime} from './staged-object-verifier.ts';
// Historical standalone scanner experiment; not part of the attachment runtime.
export interface ContentScanner {scan(bytes:Uint8Array,expectedMime:StagedMime,signal:AbortSignal):Promise<{status:'clean';mime:StagedMime}|{status:'rejected'|'unknown'}>;}

// The service must actually perform independent parsing and malware scanning in a sandbox.
// This client intentionally supports only a locally operated scanner; no user-selected URLs.
export function createLocalContentScanner(config:{port:number;token:string},http:typeof fetch=fetch):ContentScanner{
 if(!Number.isInteger(config.port)||config.port<1024||config.port>65535||!/^[A-Za-z0-9_-]{43,128}$/.test(config.token))throw new Error('CONTENT_SCANNER_UNAVAILABLE');
 const url='http://127.0.0.1:'+config.port+'/v1/scan',secret=config.token;
 return {async scan(input,mime,signal){
  try{
   if(signal.aborted||input.byteLength<1||input.byteLength>MAX_STAGED_BYTES||!isAttachmentMime(mime))return {status:'unknown'};
   const bytes=Buffer.from(input),sha256=createHash('sha256').update(bytes).digest('hex');
   const r=await http(url,{method:'POST',headers:{Authorization:'Bearer '+secret,'Content-Type':'application/octet-stream','X-Expected-Mime':mime,'X-Content-Sha256':sha256},body:bytes,cache:'no-store',redirect:'error',signal:AbortSignal.any([signal,AbortSignal.timeout(30000)])});
   if(r.status!==200||!r.body){await r.body?.cancel().catch(()=>{});return {status:'unknown'};}
   const reader=r.body.getReader();const buffer=Buffer.alloc(4096);let count=0;
   try{
    while(true){const {done,value}=await reader.read();if(done)break;if(value.byteLength>buffer.length-count)return {status:'unknown'};buffer.set(value,count);count+=value.byteLength;}
    const result=JSON.parse(buffer.subarray(0,count).toString('utf8'));
    if(signal.aborted||result?.sha256!==sha256||result?.bytes!==bytes.length)return {status:'unknown'};
    if(result.status==='rejected')return {status:'rejected'};
    if(result.status!=='clean'||result.mime!==mime||result.structuralValidation!=='passed'||result.malwareScan!=='clean')return {status:'unknown'};
    return {status:'clean',mime};
   }finally{await reader.cancel().catch(()=>{});reader.releaseLock();}
  }catch{return {status:'unknown'};}
 }};
}
