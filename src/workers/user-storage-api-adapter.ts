// Unregistered, normalized Fetch API adapter. Existing domain request
// parsers are reused. No environment, credentials, route mounting or fetch
// fallback. Provider read port is injected; authorization remains upstream.
import {ApiError} from '../http/gateway.ts';
import {dataIntakeInput} from '../http/data-intake.ts';
import {reserveInput} from '../http/attachment-service.ts';
import {attachmentPageRequest} from '../http/attachment-page.ts';
import {staffPageRequest,staffCommandInput} from '../http/staff-output-page.ts';
import {multipartRoute} from '../http/multipart.ts';
import {validateMultipartScope} from '../storage/multipart-orchestrator.ts';
import {parseMultipartProgress,partGeometry} from '../storage/multipart-contract.ts';
import {receipt} from '../storage/transfer-projections.ts';
import {parseOutputReceipt} from '../storage/output-transfer-repository.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import type {PrivateObjectStore} from '../storage/private-object-store.ts';
import {createCanonicalTransferBodyCollector,createCanonicalPartBodyCollector,type createUserStorageTransferRuntime} from '../storage/user-storage-transfer-runtime.ts';
import {storageRoute} from './storage-routes.ts';
import {planStorageBody,validateStorageQuery} from './storage-request.ts';
import {verifiedStorageDownload} from './verified-storage-download.ts';
import {MAX_IDENTITY_BODY} from './json-request.ts';
type Runtime=ReturnType<typeof createUserStorageTransferRuntime>;
type Reader=Pick<PrivateObjectStore,'destinationId'|'reader'>;
const bad=():never=>{throw new ApiError(400,'INVALID_REQUEST');};
const unavailable=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const integer=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>=1&&x<=2147483646;
function number(request:Request,key:string,min:number,max:number){
 const x=request.headers.get(key);
 if(x===null||! /^(0|[1-9][0-9]{0,9})$/.test(x)||Number(x)<min||Number(x)>max)return bad();
 return Number(x);
}
async function jsonInput(request:Request){
 const n=number(request,'content-length',1,MAX_IDENTITY_BODY);
 const bytes=new Uint8Array(await request.arrayBuffer());
 if(bytes.byteLength!==n||request.signal.aborted)return bad();
 let raw:unknown;
 try{raw=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));}catch{return bad();}
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return bad();
 return raw as Record<string,unknown>;
}
function json(value:unknown,status=200){
 return Response.json(value,{status,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
}
async function collectBody(request:Request,length:number,part:boolean,signal:AbortSignal){
 const collector=(part?createCanonicalPartBodyCollector:createCanonicalTransferBodyCollector)(length);
 if(!request.body||signal.aborted)return bad();
 const reader=request.body.getReader();let used=0,done=false;
 let rejectAbort=()=>{};
 const abort=new Promise<never>((_,reject)=>{rejectAbort=()=>reject(new ApiError(400,'INVALID_REQUEST'));});
 signal.addEventListener('abort',rejectAbort,{once:true});
 try{
  if(signal.aborted)return bad();
  for(let i=0;i<65536;i++){
   const chunk=await Promise.race([reader.read(),abort]);
   if(chunk.done){done=true;break;}
   if(chunk.value.byteLength>length-used)return bad();
   collector.append(chunk.value);used+=chunk.value.byteLength;
  }
  if(!done||used!==length||signal.aborted)return bad();
  return collector.seal();
 }finally{
  signal.removeEventListener('abort',rejectAbort);
  if(!done)void reader.cancel().catch(()=>{});
  reader.releaseLock();
 }
}
export function createUserStorageApiAdapter(runtime:Runtime,resolveReader:(id:string)=>Reader|undefined){
 if(!runtime||typeof resolveReader!=='function')return unavailable();
 return async(request:Request,deadline:AbortSignal):Promise<Response>=>{
  const u=new URL(request.url),path=u.pathname,method=request.method,route=storageRoute(path);
  if(!route||!route.methods.includes(method))return unavailable();
  validateStorageQuery(u,route);
  const plan=planStorageBody(request,route);
  const signal=AbortSignal.any([request.signal,deadline]);
  if(signal.aborted)return unavailable();
  const domain=runtime.domain;
  const group=path.match(/^\/api\/v1\/(?:organizations\/([^/]+)\/group-directory\/([^/]+)\/file-intake-control|file-intake\/([^/]+)\/([^/]+)\/(form|drafts))$/);
  if(group){
   if(group[1]){
    const scope={orgId:group[1],groupId:group[2]};
    if(method==='GET')return json(await domain.fileLifecycle({kind:'control',...scope}));
    const b=await jsonInput(request);
    if(Object.keys(b).sort().join(',')!=='confirm,expectedRevision'||b.confirm!==true||!integer(b.expectedRevision))return bad();
    return json(await domain.fileLifecycle({kind:'open',...scope,revision:b.expectedRevision}));
   }
   const scope={orgId:group[3],groupId:group[4]};
   if(group[5]==='form')return json(await domain.fileLifecycle({kind:'form',...scope}));
   const b=dataIntakeInput('create',await jsonInput(request));
   return json(await domain.fileLifecycle({kind:'create',...scope,version:b.p_version!,key:b.p_key!}),201);
  }
  const parts=multipartRoute(path);
  if(parts){
   const revision=number(request,'x-talaworks-draft-revision',1,2147483646);
   const scope=validateMultipartScope({submissionId:parts.submissionId,draftId:parts.draftId,reservationId:parts.reservationId,
    revision,caseRevision:number(request,'x-talaworks-case-revision',1,2147483646)});
   const sid=parts.sessionId!,multi=runtime.multipart;
   const progress=(raw:unknown,expected:string|null)=>{
    const p=parseMultipartProgress(raw);
    if(p.bytes>MAX_STAGED_BYTES||(expected!==null&&p.sessionId!==expected))return unavailable();
    return p;
   };
   if(parts.action==='begin')return json(progress(await multi.begin(scope,signal),null));
   if(parts.action==='status')return json(progress(await multi.status(scope,sid,signal),sid));
   if(parts.action==='finish'){
    const result=await multi.finish(scope,sid,signal);
    const p=progress(result.progress,sid);
    if(result.providerFinished!==true||p.state!=='finalize_pending')return unavailable();
    return json({progress:p,uploadFinished:true});
   }
   if(parts.action==='commit'){
    const raw=await multi.commit(scope,sid,signal),p=receipt(raw,scope.submissionId,scope.revision);
    if(p.bytes<=5000000)return unavailable();
    return json(scope.draftId===null?p:parseOutputReceipt(raw,scope.submissionId,scope.draftId,scope.revision,p.bytes));
   }
   const p=progress(await multi.status(scope,sid,signal),sid);
   const g=partGeometry(p,number(request,'x-talaworks-part-number',1,p.partCount));
   if(p.state!=='uploading'||g.offset!==number(request,'x-talaworks-part-offset',0,MAX_STAGED_BYTES-1)||g.bytes!==plan.length)return bad();
   const body=await collectBody(request,g.bytes,true,signal);
   return json(progress(await multi.uploadOwnedPart(scope,sid,g,body,signal),sid));
  }
  const m=path.match(/^\/api\/v1\/data-submissions\/([^/]+)\/(.*)$/);
  if(!m)return unavailable();
  const submission=m[1],tail=m[2];
  if(tail==='file-commands'){
   const b=dataIntakeInput('command',await jsonInput(request));
   if(b.p_command!=='save'&&b.p_command!=='submit')return bad();
   return json(await domain.fileLifecycle({kind:'command',submissionId:submission,revision:b.p_revision!,command:b.p_command,values:b.p_values??null}));
  }
  if(tail==='staff-output-pages')return json(await domain.staffOutputPage(staffPageRequest(submission,u.searchParams)));
  if(tail==='staff-output-commands'){
   const b=staffCommandInput(await jsonInput(request));
   return json(await domain.staffOutputCommand(submission,b.caseRevision,b.command));
  }
  if(tail==='approval-output-pages'){
   const p=attachmentPageRequest(submission,u.searchParams);
   return json(await domain.releasedOutputPage(submission,p.after,p.limit));
  }
  const download=tail.match(/^(submitted-attachments|approval-outputs)\/([^/]+)\/download$/);
  if(download)return verifiedStorageDownload(
   ()=>download[1]==='submitted-attachments'?domain.downloadTarget(submission,download[2]):domain.releasedOutputTarget(submission,download[2]),
   resolveReader,signal);
  const reservation=tail.match(/^(?:attachment-reservations|output-drafts\/([^/]+)\/output-reservations)(?:\/([^/]+)\/transfer)?$/);
  if(reservation){
   const draftId=reservation[1]??null;
   if(!reservation[2]){
    const b=reserveInput(await jsonInput(request));
    return json(draftId===null?await domain.reserve(submission,b):await domain.reserveOutput(submission,draftId,b),201);
   }
   const revision=number(request,'x-talaworks-draft-revision',1,2147483646),length=plan.length;
   if(length===null||length<1)return bad();
   const body=await collectBody(request,length,false,signal);
   const raw=await runtime.transferOwned({submissionId:submission,draftId,reservationId:reservation[2],
    caseRevision:draftId===null?revision:null,revision,body},signal);
   const p=draftId===null?receipt(raw,submission,revision):parseOutputReceipt(raw,submission,draftId,revision,length);
   if(p.bytes!==length)return unavailable();
   return json(p);
  }
  // Legacy metadata pages/status and cancellation require their own
  // caller-authorized identity RPC adapter. No fallback to legacy routes.
  return unavailable();
 };
}
