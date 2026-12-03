import {createOutputTransferRepository} from '../storage/output-transfer-repository.ts';
import {createStaffOutputPageRepository} from '../storage/staff-output-page-repository.ts';
import type {StaffPageRequest} from './staff-output-page.ts';
import {createOutputManagementRepository,type OutputCommand} from '../storage/output-management-repository.ts';
import {createReleasedOutputRepository} from '../storage/released-output-repository.ts';
import type {RuntimeDestination} from '../storage/destination-manifest.ts';
import {createFileLifecycle,type FileLifecycleCall} from '../storage/file-lifecycle-repository.ts';
import {Readable} from 'node:stream';
import {pipeline} from 'node:stream/promises';
import {withVerifiedDownload} from '../storage/verified-download-spool.ts';
import {readCommittedAttachment} from '../storage/attachment-download.ts';
import type {IncomingMessage,ServerResponse} from 'node:http';
import {ApiError} from './gateway.ts';
import {isAttachmentMime} from '../storage/attachment-formats.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {transferAttachment} from '../storage/attachment-transfer.ts';
import {createTransferRepository,type TransferPool,type VerifiedActor,type ReserveInput} from '../storage/transfer-repository.ts';
import type {PrivateObjectStore} from '../storage/private-object-store.ts';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const id=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
const integer=(x:unknown,min:number,max:number):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>=min&&x<=max;
export function reserveInput(b:Record<string,unknown>):ReserveInput{
 if(Object.keys(b).sort().join(',')!=='bytes,expectedRevision,idempotencyKey,mime,sha256,slotId'||!integer(b.expectedRevision,1,2147483646)||!id(b.slotId)||!id(b.idempotencyKey)||!integer(b.bytes,1,MAX_STAGED_BYTES)||!isAttachmentMime(b.mime)||typeof b.sha256!=='string'||!/^[0-9a-f]{64}$/.test(b.sha256))throw new ApiError(400,'INVALID_REQUEST');
 return {expectedRevision:b.expectedRevision,slotId:b.slotId,idempotencyKey:b.idempotencyKey,bytes:b.bytes,mime:b.mime,sha256:b.sha256};
}
export function transferHeaders(req:Pick<IncomingMessage,'headers'>){
   const length=req.headers['content-length'],rev=req.headers['x-talaworks-draft-revision'];
   if(req.headers['content-type']!=='application/octet-stream'||req.headers['transfer-encoding']||req.headers['content-encoding']||typeof length!=='string'||!/^\d{1,8}$/.test(length)||!integer(Number(length),1,MAX_STAGED_BYTES)||typeof rev!=='string'||!/^\d{1,10}$/.test(rev)||!integer(Number(rev),1,2147483646))throw new ApiError(400,'INVALID_REQUEST');
 return {length:Number(length),revision:Number(rev)};
}
function staffError(e:unknown){if(e instanceof ApiError)return e;const code=(e as {code?:string})?.code;return new ApiError(code==='42501'?403:code==='22023'?400:code==='40001'||code==='23505'?409:503,code==='42501'?'ACCESS_DENIED':code==='22023'?'INVALID_REQUEST':code==='40001'||code==='23505'?'REVISION_CONFLICT':'SERVICE_UNAVAILABLE');}
export interface AttachmentService {
 reserveOutput?(verify:()=>Promise<VerifiedActor>,submissionId:string,draftId:string,b:ReserveInput):Promise<unknown>;
 transferOutput?(verify:()=>Promise<VerifiedActor>,submissionId:string,draftId:string,reservationId:string,req:IncomingMessage,res:ServerResponse):Promise<unknown>;
 staffOutputPage?(verify:()=>Promise<VerifiedActor>,request:StaffPageRequest):Promise<unknown>;
 staffOutputCommand?(verify:()=>Promise<VerifiedActor>,submissionId:string,caseRevision:number,command:OutputCommand):Promise<unknown>;
 outputManagement?(verify:()=>Promise<VerifiedActor>,submissionId:string,command?:OutputCommand):Promise<unknown>;
 outputPage?(verify:()=>Promise<VerifiedActor>,submissionId:string,after:string|null,limit:number):Promise<unknown>;
 outputList?(verify:()=>Promise<VerifiedActor>,submissionId:string):Promise<unknown>;
 outputDownload?(verify:()=>Promise<VerifiedActor>,submissionId:string,attachmentId:string,res:ServerResponse):Promise<void>;
 fileLifecycle?(verify:()=>Promise<VerifiedActor>,call:FileLifecycleCall):Promise<unknown>;
 download?(verify:()=>Promise<VerifiedActor>,submissionId:string,attachmentId:string,res:ServerResponse):Promise<void>;
 reserve(verify:()=>Promise<VerifiedActor>,submissionId:string,b:ReserveInput):Promise<unknown>;
 transfer(verify:()=>Promise<VerifiedActor>,submissionId:string,reservationId:string,req:IncomingMessage,res:ServerResponse):Promise<unknown>;
}
// Deliberate dependency injection; no default store, DB pool or production construction.
export function createAttachmentService(pool:TransferPool,stores:ReadonlyMap<string,PrivateObjectStore>,enableFileLifecycle=false,manifest?:readonly RuntimeDestination[],outputOptions:{management:boolean;downloads:boolean;pages?:boolean;staffPages?:boolean;staffTransfers?:boolean;verifiedDownloadSpool?:boolean}={management:false,downloads:false}):AttachmentService{
 if(!stores.size)throw new Error('ATTACHMENT_SERVICE_UNAVAILABLE');
 const configured=new Map(stores);
 if(manifest&&(manifest.length!==configured.size||new Set(manifest.map(x=>x.destinationId)).size!==manifest.length||manifest.some(x=>!configured.has(x.destinationId))))throw Error('ATTACHMENT_SERVICE_UNAVAILABLE');
 const pinnedManifest=manifest?.map(x=>({...x}));
 for(const [id,store] of configured)if(store.destinationId!==id)throw new Error('ATTACHMENT_SERVICE_UNAVAILABLE');
 let active=0;const principals=new Set<string>();
 const lifecycle=enableFileLifecycle?createFileLifecycle(pool,[...configured.keys()],pinnedManifest):undefined;
 if((outputOptions.management||outputOptions.downloads||outputOptions.pages||outputOptions.staffPages||outputOptions.staffTransfers)&&!pinnedManifest?.length)throw Error('OUTPUT_RUNTIME_UNAVAILABLE');
 async function download(verify:()=>Promise<VerifiedActor>,submissionId:string,attachmentId:string,res:ServerResponse,output:boolean,viaPage=false){
   const actor=await verify();
   if(active>=2||principals.has(actor.principalId))throw new ApiError(429,'TRY_AGAIN_LATER');
   active++;principals.add(actor.principalId);
   const c=new AbortController(),timer=setTimeout(()=>c.abort(),30000),onClose=()=>{if(!res.writableFinished)c.abort();};
   res.once('close',onClose);
   try{
    const bound=async()=>{const current=await verify();if(current.principalId!==actor.principalId||current.sessionId!==actor.sessionId)throw Error();return current;};
    const repo=createTransferRepository(pool,bound,submissionId,pinnedManifest);
    const target=output?()=>createReleasedOutputRepository(pool,bound,submissionId,pinnedManifest!).downloadTarget(attachmentId,viaPage):()=>repo.downloadTarget(attachmentId);
    const headers=(length:number)=>({'Content-Type':'application/octet-stream','Content-Length':String(length),'Content-Disposition':'attachment','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff','Content-Security-Policy':"default-src 'none'; sandbox"});
    if(outputOptions.verifiedDownloadSpool){
     // Keep the existing shared admission slot until the response stream closes.
     await withVerifiedDownload(target,id=>configured.get(id),c.signal,async result=>{
      if(c.signal.aborted||res.destroyed)throw Error();
      res.writeHead(200,headers(result.length));
      await pipeline(Readable.from(result.chunks,{objectMode:false,highWaterMark:65536}),res,{signal:c.signal});
     });
    }else{
     const result=await readCommittedAttachment(target,id=>configured.get(id),c.signal);
     if(c.signal.aborted||res.destroyed)throw Error();
     res.writeHead(200,headers(result.bytes.length));
     res.end(result.bytes);
    }
   }catch{if(res.headersSent){res.destroy();return;}throw new ApiError(403,'ATTACHMENT_READ_UNAVAILABLE');}
   finally{clearTimeout(timer);res.off('close',onClose);active--;principals.delete(actor.principalId);}
 }

 async function transfer(verify:()=>Promise<VerifiedActor>,submissionId:string,reservationId:string,req:IncomingMessage,res:ServerResponse,draftId?:string){
   const {length,revision:rev}=transferHeaders(req);
   const actor=await verify();
   if(active>=2||principals.has(actor.principalId))throw new ApiError(429,'TRY_AGAIN_LATER');
   active++;principals.add(actor.principalId);
   const controller=new AbortController();
   const timer=setTimeout(()=>{controller.abort();req.destroy();},45000);
   const onClose=()=>{if(!res.writableEnded)controller.abort();};
   res.once('close',onClose);
   try{
    const bytes=Buffer.alloc(Number(length));let read=0;
    for await(const chunk of req){
     const b=Buffer.isBuffer(chunk)?chunk:Buffer.from(chunk);
     if(controller.signal.aborted||b.length>bytes.length-read){req.destroy();throw new ApiError(413,'REQUEST_TOO_LARGE');}
     bytes.set(b,read);read+=b.length;
    }
    if(read!==bytes.length||controller.signal.aborted)throw new ApiError(400,'INVALID_REQUEST');
    const bound=async()=>{const current=await verify();if(current.principalId!==actor.principalId||current.sessionId!==actor.sessionId)throw new ApiError(401,'SIGN_IN_REQUIRED');return current;};
    const input={reservationId,expectedRevision:Number(rev),bytes};
    return draftId===undefined?await transferAttachment(input,createTransferRepository(pool,bound,submissionId,pinnedManifest),id=>configured.get(id),controller.signal):await transferAttachment(input,createOutputTransferRepository(pool,bound,submissionId,draftId,pinnedManifest!),id=>configured.get(id),controller.signal);
   }catch(e){if(e instanceof ApiError)throw e;throw new ApiError(409,'ATTACHMENT_TRANSFER_UNCONFIRMED');}
   finally{clearTimeout(timer);res.off('close',onClose);principals.delete(actor.principalId);active--;}
  }
 return {
  ...(outputOptions.staffPages&&outputOptions.staffTransfers?{
   reserveOutput:async(verify:()=>Promise<VerifiedActor>,submissionId:string,draftId:string,b:ReserveInput)=>{
    try{return await createOutputTransferRepository(pool,verify,submissionId,draftId,pinnedManifest!).reserve(b);}catch(e){throw staffError(e);}
   },
   transferOutput:(verify:()=>Promise<VerifiedActor>,submissionId:string,draftId:string,reservationId:string,req:IncomingMessage,res:ServerResponse)=>transfer(verify,submissionId,reservationId,req,res,draftId)
  }:{}),
  ...(lifecycle?{fileLifecycle:async(verify:()=>Promise<VerifiedActor>,call:FileLifecycleCall)=>{
   try{return await lifecycle(verify,call);}catch(e){if(e instanceof ApiError)throw e;const code=(e as {code?:string})?.code;throw new ApiError(code==='42501'?403:code==='22023'?400:code==='40001'||code==='23505'?409:503,code==='42501'?'ACCESS_DENIED':code==='22023'?'INVALID_REQUEST':code==='40001'||code==='23505'?'REVISION_CONFLICT':'SERVICE_UNAVAILABLE');}
  }}:{}),

  ...(outputOptions.staffPages?{
   staffOutputPage:async(verify:()=>Promise<VerifiedActor>,request:StaffPageRequest)=>{
    try{return await createStaffOutputPageRepository(pool,verify,pinnedManifest!).page(request);}catch(e){throw staffError(e);}
   },
   staffOutputCommand:async(verify:()=>Promise<VerifiedActor>,submissionId:string,caseRevision:number,command:OutputCommand)=>{
    try{return await createStaffOutputPageRepository(pool,verify,pinnedManifest!).command(submissionId,caseRevision,command);}catch(e){throw staffError(e);}
   }
  }:{}),
  ...(outputOptions.management?{outputManagement:async(verify:()=>Promise<VerifiedActor>,submissionId:string,command?:OutputCommand)=>{
   try{const r=createOutputManagementRepository(pool,verify,submissionId,pinnedManifest!);return command?await r.command(command):await r.status();}
   catch(e){if(e instanceof ApiError)throw e;const code=(e as {code?:string})?.code;throw new ApiError(code==='42501'?403:code==='22023'?400:code==='40001'||code==='23505'?409:503,code==='42501'?'ACCESS_DENIED':code==='22023'?'INVALID_REQUEST':code==='40001'||code==='23505'?'REVISION_CONFLICT':'SERVICE_UNAVAILABLE');}
  }}:{}),
  ...(outputOptions.pages?{outputPage:async(verify:()=>Promise<VerifiedActor>,submissionId:string,after:string|null,limit:number)=>{
   try{return await createReleasedOutputRepository(pool,verify,submissionId,pinnedManifest!).page(after,limit);}catch{throw new ApiError(403,'ATTACHMENT_READ_UNAVAILABLE');}
  }}:{}),
  ...(outputOptions.downloads?{outputList:async(verify:()=>Promise<VerifiedActor>,submissionId:string)=>{
   try{return await createReleasedOutputRepository(pool,verify,submissionId,pinnedManifest!).list();}catch{throw new ApiError(403,'ATTACHMENT_READ_UNAVAILABLE');}
  }}:{}),
  ...(outputOptions.downloads||outputOptions.pages?{outputDownload:(verify:()=>Promise<VerifiedActor>,submissionId:string,attachmentId:string,res:ServerResponse)=>download(verify,submissionId,attachmentId,res,true,outputOptions.pages===true)}:{}),
  download:(verify,submissionId,attachmentId,res)=>download(verify,submissionId,attachmentId,res,false),
  async reserve(verify,submissionId,b){
   try{return await createTransferRepository(pool,verify,submissionId,pinnedManifest).reserve(b);}
   catch(e){if(e instanceof ApiError)throw e;throw new ApiError(409,'ATTACHMENT_RESERVATION_UNCONFIRMED');}
  },
  transfer:(verify,submissionId,reservationId,req,res)=>transfer(verify,submissionId,reservationId,req,res)
 };
}
