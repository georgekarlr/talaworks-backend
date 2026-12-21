import type {IncomingMessage,ServerResponse} from 'node:http';
import {createHash} from 'node:crypto';
import {ApiError} from './gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import type {prepareMultipartService} from '../storage/multipart-runtime.ts';
import {createMultipartBodyCollector,validateMultipartScope,type MultipartScope,type OwnedMultipartBody,type PartGeometry} from '../storage/multipart-orchestrator.ts';
import {parseMultipartProgress,type PartIntent} from '../storage/multipart-contract.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {isAttachmentMime} from '../storage/attachment-formats.ts';
type LegacyMultipartFactory=Awaited<ReturnType<typeof prepareMultipartService>>;
export type MultipartServiceFactory=(verify:Parameters<LegacyMultipartFactory>[0])=>ReturnType<LegacyMultipartFactory>&{uploadOwnedPart?:(scope:MultipartScope,sessionId:string,geometry:PartGeometry,body:OwnedMultipartBody,signal:AbortSignal)=>Promise<ReturnType<typeof parseMultipartProgress>>};
const invalid=():never=>{throw new ApiError(400,'INVALID_REQUEST');};
const unavailable=():never=>{throw new ApiError(503,'MULTIPART_OUTCOME_UNCONFIRMED');};
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
type Action='begin'|'status'|'part'|'finish'|'commit';
type Route={submissionId:string;draftId:string|null;reservationId:string;sessionId:string|null;action:Action};
export function multipartRoute(path:string):Route|null{
 const m=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/(?:(?:output-drafts\/([^/]+)\/output-reservations)|attachment-reservations)\/([^/]+)\/multipart(?:\/([^/]+)\/(status|part|finish|commit))?$/);
 if(!m)return null;
 return {submissionId:m[1],draftId:m[2]??null,reservationId:m[3],sessionId:m[4]??null,action:(m[5]??'begin') as Action};
}
function headerNumber(req:IncomingMessage,name:string,min:number,max:number){
 const x=req.headers[name];
 if(typeof x!=='string'||!/^(0|[1-9]\d{0,9})$/.test(x)||Number(x)<min||Number(x)>max)return invalid();
 return Number(x);
}
function headers(req:IncomingMessage,r:Route){
 if(req.headers['transfer-encoding']!==undefined||req.headers['content-encoding']!==undefined||req.headers.expect!==undefined)return invalid();
 if(!uuid(r.submissionId)||!uuid(r.reservationId)||r.draftId!==null&&!uuid(r.draftId)||r.sessionId!==null&&!uuid(r.sessionId))return invalid();
 let scope:MultipartScope;
 try{scope=validateMultipartScope({submissionId:r.submissionId,draftId:r.draftId,reservationId:r.reservationId,caseRevision:headerNumber(req,'x-talaworks-case-revision',1,2147483646),revision:headerNumber(req,'x-talaworks-draft-revision',1,2147483646)});}catch{return invalid();}
 if(r.action!=='part'){
  if(req.headers['content-length']!==undefined&&req.headers['content-length']!=='0'||req.headers['x-talaworks-part-number']!==undefined||req.headers['x-talaworks-part-offset']!==undefined)return invalid();
  return {scope,part:null};
 }
 if(req.headers['content-type']!=='application/octet-stream')throw new ApiError(415,'BINARY_REQUIRED');
 return {scope,part:{partNumber:headerNumber(req,'x-talaworks-part-number',1,10000),offset:headerNumber(req,'x-talaworks-part-offset',0,MAX_STAGED_BYTES-1),bytes:headerNumber(req,'content-length',1,MAX_STAGED_BYTES)}};
}
async function readPart(req:IncomingMessage,bytes:number,signal:AbortSignal){
 if(signal.aborted)return unavailable();
 const buffer=Buffer.alloc(bytes);let used=0;
 const abort=()=>req.destroy();
 signal.addEventListener('abort',abort,{once:true});
 try{
  for await(const chunk of req){
   const b=Buffer.isBuffer(chunk)?chunk:Buffer.from(chunk);
   if(signal.aborted||b.length>bytes-used)return invalid();
   b.copy(buffer,used);used+=b.length;
  }
  if(signal.aborted||used!==bytes||!req.complete)return invalid();
  return buffer;
 }finally{signal.removeEventListener('abort',abort);}
}
async function readOwnedPart(req:IncomingMessage,bytes:number,signal:AbortSignal){
 if(signal.aborted)return unavailable();
 const collector=createMultipartBodyCollector(bytes);let used=0;
 const abort=()=>req.destroy();
 signal.addEventListener('abort',abort,{once:true});
 try{
  for await(const chunk of req){
   const b=chunk instanceof Uint8Array?chunk:Buffer.from(chunk);
   if(signal.aborted||b.length>bytes-used)return invalid();
   collector.append(b);used+=b.length;
  }
  if(signal.aborted||used!==bytes||!req.complete)return invalid();
  return collector.seal();
 }finally{signal.removeEventListener('abort',abort);}
}
function progress(raw:unknown,sessionId:string|null){
 const p=parseMultipartProgress(raw);
 if(p.bytes>MAX_STAGED_BYTES||sessionId!==null&&p.sessionId!==sessionId)return unavailable();
 return p;
}
function receipt(raw:unknown,s:MultipartScope){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return unavailable();
 const r=raw as Record<string,unknown>;
 if(Object.keys(r).sort().join(',')!==(s.draftId===null?'attachmentId,bytes,mime,revision,slotId,submissionId':'attachmentId,bytes,draftId,mime,revision,slotId,submissionId')||
 !uuid(r.attachmentId)||!uuid(r.slotId)||r.submissionId!==s.submissionId||r.revision!==s.revision+1||
 typeof r.bytes!=='number'||!Number.isSafeInteger(r.bytes)||r.bytes<5000001||r.bytes>MAX_STAGED_BYTES||!isAttachmentMime(r.mime)||s.draftId!==null&&r.draftId!==s.draftId)return unavailable();
 return {attachmentId:r.attachmentId,submissionId:s.submissionId,slotId:r.slotId,revision:r.revision,bytes:r.bytes,mime:r.mime,...(s.draftId===null?{}:{draftId:s.draftId})};
}
// Process-local admission only; edge limits still required. Never read bytes or
// allocate a part until the verified actor has acquired an admission slot.
export function createMultipartHttpHandler(factory:MultipartServiceFactory){
 const active=new Set<string>();let count=0;
 return async(req:IncomingMessage,res:ServerResponse,r:Route,verify:()=>Promise<VerifiedActor>)=>{
  const {scope,part}=headers(req,r);
  const actor=await verify();
  if(!uuid(actor?.principalId)||!uuid(actor?.sessionId))throw new ApiError(403,'ACCESS_DENIED');
  if(count>=2||active.has(actor.principalId))throw new ApiError(429,'TRY_AGAIN_LATER');
  count++;active.add(actor.principalId);
  const controller=new AbortController();
  const onClose=()=>{if(!res.writableFinished)controller.abort();};
  const timer=setTimeout(()=>controller.abort(),60000);timer.unref();
  res.once('close',onClose);
  try{
   const signal=controller.signal;
   if(res.destroyed||req.aborted||signal.aborted)return unavailable();
   const bound=async()=>{const current=await verify();if(current.principalId!==actor.principalId||current.sessionId!==actor.sessionId)throw new ApiError(403,'ACCESS_DENIED');return current;};
   const service=factory(bound),sid=r.sessionId!;
   if(r.action==='begin')return progress(await service.begin(scope,signal),null);
   if(r.action==='status')return progress(await service.status(scope,sid,signal),sid);
   if(r.action==='commit')return receipt(await service.commit(scope,sid,signal),scope);
   if(r.action==='finish'){
    const result=await service.finish(scope,sid,signal);
    if(!result||Object.keys(result).sort().join(',')!=='progress,providerFinished'||result.providerFinished!==true)return unavailable();
    const p=progress(result.progress,sid);
    if(p.state!=='finalize_pending')return unavailable();
    return {progress:p,uploadFinished:true};
   }
   if(!part||part.offset+part.bytes>MAX_STAGED_BYTES)return invalid();
   // Check scope and expected part geometry before reading the binary body.
   const p=progress(await service.status(scope,sid,signal),sid);
   if(p.state!=='uploading'||part.partNumber>p.partCount||part.offset!==(part.partNumber-1)*p.partBytes||part.bytes!==Math.min(p.partBytes,p.bytes-part.offset))return invalid();
   if(service.uploadOwnedPart){
    const body=await readOwnedPart(req,part.bytes,signal);
    return progress(await service.uploadOwnedPart(scope,sid,part,body,signal),sid);
   }
   const bytes=await readPart(req,part.bytes,signal);
   const intent:PartIntent={...part,sha1:createHash('sha1').update(bytes).digest('hex'),sha256:createHash('sha256').update(bytes).digest('hex')};
   return progress(await service.uploadPart(scope,sid,intent,bytes,signal),sid);
  }catch(e){if(e instanceof ApiError)throw e;return unavailable();}
  finally{clearTimeout(timer);res.off('close',onClose);active.delete(actor.principalId);count--;}
 };
}
