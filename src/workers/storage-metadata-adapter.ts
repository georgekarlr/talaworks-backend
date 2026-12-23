// Caller-authorized metadata bridge. No object provider, generic
// RPC name from a client, or file deletion. Use the existing bounded pages.
import {acknowledgmentInput} from '../http/data-processing.ts';
import {ApiError} from '../http/gateway.ts';
import {attachmentPageRequest,attachmentPageProjection} from '../http/attachment-page.ts';
import {draftPageRequest,draftPageProjection} from '../http/draft-attachment-page.ts';
import {attachmentPlanInput} from '../http/attachment-plan.ts';
import {isAttachmentMime} from '../storage/attachment-formats.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {storageId as id} from '../storage/user-storage-repository-scope.ts';
import {storageRoute} from './storage-routes.ts';
import {planStorageBody,validateStorageQuery} from './storage-request.ts';
export type MetadataRpcName='tw_d2_acknowledge_output'|'tw_d2_my_attachment_page'|'tw_d2_submitted_attachment_page'|'tw_d2_my_attachment_status'|'tw_d2_request_attachment_removal';
export type MetadataRpc=(name:MetadataRpcName,args:Record<string,unknown>)=>Promise<unknown>;
const bad=():never=>{throw new ApiError(400,'INVALID_REQUEST');};
const unavailable=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const whole=(x:unknown,min=1,max=2147483646):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
function record(raw:unknown,keys:string):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return unavailable();
 return raw as Record<string,unknown>;
}
export function metadataRoute(path:string,method:string){
 const route=storageRoute(path);
 if(!route||!route.methods.includes(method))return null;
 const m=/^\/api\/v1\/data-submissions\/([^/]+)\/(output-acknowledgment|draft-attachment-pages|submitted-attachment-pages|attachments|attachment-reservations\/([^/]+)\/remove)$/.exec(path);
 if(!m)return null;
 if(m[2]==='output-acknowledgment')return {submissionId:m[1],kind:'acknowledge',reservationId:null} as const;
 return {submissionId:m[1],kind:m[3]?'cancel':m[2]==='attachments'?'status':m[2]==='draft-attachment-pages'?'draftPage':'submittedPage',reservationId:m[3]??null} as const;
}
export function projectAttachmentStatus(raw:unknown,submissionId:string){
 const v=record(raw,'canUpload,cleanupAvailable,items,revision,ruleVersion,slots,submissionId');
 if(v.submissionId!==submissionId||!whole(v.revision)||!whole(v.ruleVersion)||
   typeof v.canUpload!=='boolean'||typeof v.cleanupAvailable!=='boolean'||!Array.isArray(v.items)||v.items.length>1000||!Array.isArray(v.slots))return unavailable();
 let slots;
 try{slots=attachmentPlanInput({confirm:true,expectedRevision:1,mode:v.slots.length?'talaworks_managed':'none',destinationId:null,slots:v.slots}).p_payload.slots;}catch{return unavailable();}
 const ids=new Set<string>(),slotIds=new Set(slots.map(x=>x.slotId));
 const items=v.items.map(rawItem=>{
  const x=record(rawItem,'attachmentId,bytes,canRemove,expiresAt,mime,reservationId,slotId,status');
  if(!id(x.reservationId)||ids.has(x.reservationId)||!id(x.slotId)||!slotIds.has(x.slotId)||
   !whole(x.bytes,1,MAX_STAGED_BYTES)||!whole(x.expiresAt,1,Number.MAX_SAFE_INTEGER)||!isAttachmentMime(x.mime)||
   typeof x.status!=='string'||!['reserved','expired','unconfirmed','committed','removal_pending'].includes(x.status)||
   !(x.attachmentId===null||id(x.attachmentId))||(x.status==='committed')!==(x.attachmentId!==null)||
   typeof x.canRemove!=='boolean'||x.canRemove&&(!v.cleanupAvailable||!['reserved','expired'].includes(String(x.status))))return unavailable();
  ids.add(x.reservationId);
  return {reservationId:x.reservationId,slotId:x.slotId,bytes:x.bytes,mime:x.mime,expiresAt:x.expiresAt,
   status:x.status,attachmentId:x.attachmentId,canRemove:x.canRemove};
 });
 return {submissionId,revision:v.revision,ruleVersion:v.ruleVersion,canUpload:v.canUpload,cleanupAvailable:v.cleanupAvailable,slots,items};
}
// Require the same approved release the applicant reviewed, including
// read-only replays after staff have closed the submission.
function confirmedHistory(raw:unknown,submissionId:string,releaseId:string){
 const result=record(raw,'submissionId,workflow');
 const w=record(result.workflow,'closedAt,decision,history,outputReceipt,state');
 const dated=(x:unknown)=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.test(x)&&Number.isFinite(Date.parse(x));
 if(result.submissionId!==submissionId||w.decision!=='approved'||
   !(w.state==='approved'&&w.closedAt===null||w.state==='closed'&&dated(w.closedAt))||
   !Array.isArray(w.history)||w.history.length>3)return unavailable();
 for(const row of w.history){
  const event=record(row,'createdAt,reason,state');
  if(!dated(event.createdAt)||typeof event.reason!=='string'||event.reason.length>1000||
    typeof event.state!=='string'||!['in_review','approved','closed'].includes(event.state))return unavailable();
 }
 const r=record(w.outputReceipt,'acknowledgedAt,documentCount,releaseId');
 if(r.releaseId!==releaseId||!dated(r.acknowledgedAt)||!whole(r.documentCount,1,Number.MAX_SAFE_INTEGER))return unavailable();
 return result;
}
export function createStorageMetadataAdapter(rpc:MetadataRpc,allowCancellation=false,allowAcknowledgment=false){
 if(typeof rpc!=='function'||typeof allowCancellation!=='boolean'||typeof allowAcknowledgment!=='boolean')return unavailable();
 return async(request:Request,signal:AbortSignal)=>{
  const u=new URL(request.url),m=metadataRoute(u.pathname,request.method),route=storageRoute(u.pathname);
  if(!m||!route||signal.aborted||request.signal.aborted)return unavailable();
  validateStorageQuery(u,route);
  const plan=planStorageBody(request,route);
  const json=(value:unknown)=>{if(signal.aborted||request.signal.aborted)return unavailable();return Response.json(value,{headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});};
  if(m.kind==='draftPage'){
   const p=draftPageRequest(m.submissionId,u.searchParams);
   const raw=await rpc('tw_d2_my_attachment_page',{p_submission:p.submissionId,p_revision:p.revision,p_after:p.after,p_limit:p.limit});
   const projected=draftPageProjection(raw,p);
   // Historical page projection already validates exact fields. Refuse
   // pre-canonical cleanup eligibility rather than advertise removal.
   if(projected.items instanceof Array&&projected.items.some(x=>x.canRemove&&!['reserved','expired'].includes(String(x.status))))return unavailable();
   return json(projected);
  }
  if(m.kind==='submittedPage'){
   const p=attachmentPageRequest(m.submissionId,u.searchParams);
   return json(attachmentPageProjection(await rpc('tw_d2_submitted_attachment_page',{p_submission:p.submissionId,p_after:p.after,p_limit:p.limit}),p));
  }
  if(m.kind==='status')return json(projectAttachmentStatus(await rpc('tw_d2_my_attachment_status',{p_submission:m.submissionId}),m.submissionId));
  // Both mutations are explicit and session-bound. Never retry a lost reply.
  const permitted=m.kind==='acknowledge'?allowAcknowledgment:allowCancellation;
  if(!permitted)return unavailable();
  if(plan.kind!=='json'||plan.length===null||plan.length<1||plan.length>16384)return bad();
  const bytes=await request.arrayBuffer();
  if(bytes.byteLength!==plan.length||signal.aborted)return bad();
  let raw:unknown;
  try{raw=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));}catch{return bad();}
  if(!raw||typeof raw!=='object'||Array.isArray(raw))return bad();
  const v=raw as Record<string,unknown>;
  if(m.kind==='acknowledge'){
   const input=acknowledgmentInput(v);
   const result=await rpc('tw_d2_acknowledge_output',{p_id:m.submissionId,...input});
   return json(confirmedHistory(result,m.submissionId,input.p_release));
  }
  if(Object.keys(v).sort().join(',')!=='confirm,expectedRevision')return bad();
  if(v.confirm!==true||!whole(v.expectedRevision)||!id(m.reservationId))return bad();
  const projected=projectAttachmentStatus(await rpc('tw_d2_request_attachment_removal',{p_submission:m.submissionId,p_res:m.reservationId,p_revision:v.expectedRevision,p_confirm:true}),m.submissionId);
  // An already released reservation can return an unchanged revision. An
  // active or removal-pending target is never proof of cancellation.
  if((projected.revision!==v.expectedRevision&&projected.revision!==v.expectedRevision+1)||
     projected.items.some(item=>item.reservationId===m.reservationId))return unavailable();
  return json(projected);
 };
}
