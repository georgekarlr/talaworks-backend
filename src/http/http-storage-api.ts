// Candidate adapter for the existing HTTP contracts. Not registered with
// the production Worker. No SQL pool or filesystem download spool.
import type {IncomingMessage,ServerResponse} from 'node:http';
import type {createHttpStorageRuntime} from '../storage/http-storage-runtime.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import type {OnlineConfig} from './gateway.ts';
import {ApiError} from './gateway.ts';
import {transferHeaders,type AttachmentService} from './attachment-service.ts';
import type {MultipartServiceFactory} from './multipart.ts';
type Runtime=NonNullable<ReturnType<typeof createHttpStorageRuntime>>;
type Verify=()=>Promise<VerifiedActor>;
const id=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const unavailable=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
function safe<T>(work:()=>Promise<T>):Promise<T>{
 return Promise.resolve().then(work).catch(e=>{if(e instanceof ApiError)throw e;return unavailable();});
}
export function composeHttpStorageApi(config:OnlineConfig,runtime:Runtime){
 if(!config.groupDirectoryEnabled||!config.groupIntakeSettingsEnabled||!config.dataIntakeEnabled||!config.dataProcessingEnabled||!config.attachmentPlanningEnabled)return unavailable();
 const c=runtime.capabilities;
 if(!c.fileLifecycle||!c.attachmentTransfer||!c.attachmentDownload)return unavailable();
 const requests=new Set<string>();let active=0;
 // Isolate-local bound shared by single transfer and verified downloads.
 // Distributed admission and multipart cross-operation limits remain required.
 async function admit<T>(verify:Verify,work:(scope:ReturnType<Runtime['forRequest']>)=>Promise<T>){
  const actor=await verify();
  if(!id(actor?.principalId)||!id(actor?.sessionId))throw new ApiError(403,'ACCESS_DENIED');
  const key=actor.principalId;
  if(active>=2||requests.has(key))throw new ApiError(429,'TRY_AGAIN_LATER');
  active++;requests.add(key);
  try{
   const bound=async()=>{const next=await verify();if(next.principalId!==actor.principalId||next.sessionId!==actor.sessionId)throw new ApiError(401,'SIGN_IN_REQUIRED');return next;};
   return await work(runtime.forRequest(bound));
  }finally{active--;requests.delete(key);}
 }
 async function transfer(verify:Verify,submissionId:string,reservationId:string,req:IncomingMessage,res:ServerResponse,draftId?:string){
  const {length,revision}=transferHeaders(req);
  return admit(verify,async scope=>{
   const controller=new AbortController(),timer=setTimeout(()=>{controller.abort();req.destroy();},45000);
   const closed=()=>{if(!res.writableFinished)controller.abort();};
   res.once('close',closed);
   try{
    const bytes=Buffer.alloc(length);let offset=0;
    for await(const chunk of req){
     const b=Buffer.isBuffer(chunk)?chunk:Buffer.from(chunk);
     if(controller.signal.aborted||b.length>length-offset){req.destroy();throw new ApiError(413,'REQUEST_TOO_LARGE');}
     bytes.set(b,offset);offset+=b.length;
    }
    if(offset!==length||!req.complete||controller.signal.aborted||res.destroyed)throw new ApiError(400,'INVALID_REQUEST');
    const input={reservationId,expectedRevision:revision,bytes};
    return draftId===undefined?await scope.transfer(submissionId,input,controller.signal):await scope.transferOutput!(submissionId,draftId,input,controller.signal);
   }catch(e){if(e instanceof ApiError)throw e;throw new ApiError(409,'ATTACHMENT_TRANSFER_UNCONFIRMED');}
   finally{clearTimeout(timer);res.off('close',closed);}
  });
 }
 async function download(verify:Verify,submissionId:string,attachmentId:string,res:ServerResponse,output:boolean){
  return admit(verify,async scope=>{
   const controller=new AbortController(),timer=setTimeout(()=>{controller.abort();if(res.headersSent&&!res.writableFinished)res.destroy();},30000);
   const closed=()=>{if(!res.writableFinished)controller.abort();};
   res.once('close',closed);
   try{
    const result=output?await scope.outputDownload!(submissionId,attachmentId,controller.signal):await scope.download(submissionId,attachmentId,controller.signal);
    if(controller.signal.aborted||res.destroyed)throw Error();
    res.writeHead(200,{'Content-Type':'application/octet-stream','Content-Length':String(result.bytes.length),'X-TalaWorks-Verified-Length':String(result.bytes.length),'Content-Disposition':'attachment','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff','Content-Security-Policy':"default-src 'none'; sandbox"});
    // Hold admission until the buffered bytes are handed to the response.
    await new Promise<void>((resolve,reject)=>{
     const clear=()=>{res.off('close',close);res.off('finish',finish);res.off('error',close);controller.signal.removeEventListener('abort',abort);};
     const close=()=>{clear();reject(Error());};
     const finish=()=>{clear();resolve();};
     const abort=()=>{clear();res.destroy();reject(Error());};
     res.once('close',close);res.once('finish',finish);res.once('error',close);
     controller.signal.addEventListener('abort',abort,{once:true});
     if(controller.signal.aborted||res.destroyed)return abort();
     try{res.end(result.bytes);}catch{close();}
    });
   }catch{if(res.headersSent){res.destroy();return;}throw new ApiError(403,'ATTACHMENT_READ_UNAVAILABLE');}
   finally{clearTimeout(timer);res.off('close',closed);}
  });
 }
 const service:AttachmentService={
  fileLifecycle:(verify,call)=>safe(()=>runtime.forRequest(verify).fileLifecycle(call)),
  reserve:async(verify,submission,input)=>{try{return await runtime.forRequest(verify).reserve(submission,input);}catch(e){if(e instanceof ApiError)throw e;throw new ApiError(409,'ATTACHMENT_RESERVATION_UNCONFIRMED');}},
  transfer:(verify,submission,reservation,req,res)=>transfer(verify,submission,reservation,req,res),
  download:(verify,submission,attachment,res)=>download(verify,submission,attachment,res,false),
  ...(c.staffOutputPages?{
   staffOutputPage:(verify,request)=>safe(()=>runtime.forRequest(verify).staffOutputPage!(request)),
   staffOutputCommand:(verify,submission,revision,command)=>safe(()=>runtime.forRequest(verify).staffOutputCommand!(submission,revision,command))
  }:{}),
  ...(c.staffOutputTransfers?{
   reserveOutput:(verify,submission,draft,input)=>safe(()=>runtime.forRequest(verify).reserveOutput!(submission,draft,input)),
   transferOutput:(verify,submission,draft,reservation,req,res)=>transfer(verify,submission,reservation,req,res,draft)
  }:{}),
  // Existing page capability promises both the page and its download path.
  ...(c.releasedOutputPages&&c.approvalOutputDownloads?{
   outputPage:(verify,submission,after,limit)=>safe(()=>runtime.forRequest(verify).outputPage!(submission,after,limit)),
   outputDownload:(verify,submission,attachment,res)=>download(verify,submission,attachment,res,true)
  }:{})
 };
 const multipartFactory:MultipartServiceFactory|undefined=c.attachmentMultipart?(verify=>{
  const scope=runtime.forRequest(verify);
  const pick=(s:{draftId:string|null})=>{
   const adapter=s.draftId===null?scope.multipart:c.staffMultipart?scope.staffMultipart:undefined;
   if(!adapter)return unavailable();return adapter;
  };
  return {
   begin:(s,signal)=>pick(s).begin(s,signal),
   status:(s,sid,signal)=>pick(s).status(s,sid,signal),
   uploadPart:(s,sid,intent,bytes,signal)=>pick(s).uploadPart(s,sid,intent,bytes,signal),
   finish:(s,sid,signal)=>pick(s).finish(s,sid,signal),
   commit:(s,sid,signal)=>pick(s).commit(s,sid,signal)
  };
 }):undefined;
 // These flags apply only to the isolated candidate app; caller-authorized
 // pages/status/removal continue using the existing gateway in createApp.
 return Object.freeze({config:{...config,draftAttachmentPagesEnabled:true,attachmentPagesEnabled:true,multipartHttpEnabled:c.attachmentMultipart,staffMultipartHttpEnabled:c.staffMultipart},service:Object.freeze(service),multipartFactory});
}
