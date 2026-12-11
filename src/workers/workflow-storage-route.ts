// Closed candidate route and narrow outbound policy. No production mount.
import {ApiError} from '../http/gateway.ts';
import {WORKFLOW_SINGLE_LIMIT} from '../storage/workflow-attachment-transaction-contract.ts';
import {WORKFLOW_PRIVATE_RPC} from '../storage/workflow-attachment-private-transport.ts';
import {WORKFLOW_SIGNED_FIELDS} from '../storage/workflow-attachment-signed-contract.ts';
import {parseWorkflowTransferRequest} from '../storage/workflow-attachment-contract.ts';
import type {StorageOutboundLane} from './user-storage-outbound-policy.ts';
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const bad=():never=>{throw new ApiError(400,'INVALID_REQUEST');};
const uuid='([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})';
const prefix='/api/v1/organizations/'+uuid+'/group-directory/'+uuid+'/workflow-applications/'+uuid+'/visits/'+uuid+'/steps/'+uuid+'/submissions/'+uuid+'/fields/'+uuid;
const pattern=new RegExp('^'+prefix+'/attachment-reservations/'+uuid+'/transfer$');
export const WORKFLOW_TRANSFER_HEADERS=Object.freeze(['authorization','content-type','x-talaworks-contract','x-talaworks-visit-revision','x-talaworks-step-revision','x-talaworks-submission-revision']);
export function workflowTransferRoute(path:string){
 const m=pattern.exec(path);
 if(!m)return undefined;
 const [,organizationId,groupId,applicationId,visitId,stepInstanceId,submissionId,fieldId,reservationId]=m;
 return Object.freeze({reservationId,scope:Object.freeze({organizationId,groupId,applicationId,visitId,stepInstanceId,submissionId,fieldId})});
}
function revision(h:Headers,name:string){
 const raw=h.get(name);
 if(raw===null||!/^[1-9][0-9]{0,9}$/.test(raw)||Number(raw)>2147483646)return bad();
 return Number(raw);
}
export function planWorkflowTransfer(request:Request){
 const u=new URL(request.url),route=workflowTransferRoute(u.pathname),h=request.headers;
 if(!route||u.search||request.method!=='POST'||h.has('expect')||h.has('content-encoding')||h.has('transfer-encoding')||!request.body)return bad();
 if(h.get('content-type')!=='application/octet-stream')throw new ApiError(415,'BINARY_REQUIRED');
 const raw=h.get('content-length');
 if(raw===null||!/^[1-9][0-9]{0,9}$/.test(raw))return bad();
 const length=Number(raw);
 if(length>WORKFLOW_SINGLE_LIMIT)throw new ApiError(413,'REQUEST_TOO_LARGE');
 const scope={...route.scope,visitRevision:revision(h,'x-talaworks-visit-revision'),stepRevision:revision(h,'x-talaworks-step-revision'),submissionRevision:revision(h,'x-talaworks-submission-revision')};
 const headers=new Headers();
 for(const k of [...WORKFLOW_TRANSFER_HEADERS,'origin']){const value=h.get(k);if(value!==null)headers.set(k,value);}
 return Object.freeze({request:parseWorkflowTransferRequest({scope,reservationId:route.reservationId}),body:{kind:'binary' as const,length,max:length,headers}});
}
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
const endpointPatterns=[
 ['reserve','POST','/attachment-reservations'],['cancel','POST','/attachment-reservations/'+uuid+'/cancel'],['reservationPage','GET','/reservation-pages'],['receipt','GET','/attachment-reservations/'+uuid+'/receipt'],
 ['detach','POST','/attachments/'+uuid+'/detach'],['page','GET','/attachments'],['download','GET','/attachments/'+uuid+'/download']
] as const;
export type MultipartRouteKind='multipartBegin'|'multipartStatus'|'multipartPart'|'multipartFinish'|'multipartCommit';
export type WorkflowRouteKind='transfer'|'reserve'|'receipt'|'page'|'download'|'cancel'|'reservationPage'|'detach'|MultipartRouteKind;
const multipartPatterns=[
 ['multipartBegin','POST','/attachment-reservations/'+uuid+'/multipart'],
 ['multipartStatus','GET','/attachment-reservations/'+uuid+'/multipart/'+uuid],
 ['multipartPart','POST','/attachment-reservations/'+uuid+'/multipart/'+uuid+'/parts/([12])'],
 ['multipartFinish','POST','/attachment-reservations/'+uuid+'/multipart/'+uuid+'/finish'],
 ['multipartCommit','POST','/attachment-reservations/'+uuid+'/multipart/'+uuid+'/commit']
] as const;
export function workflowMultipartRoute(path:string){
 for(const [kind,method,suffix] of multipartPatterns){
  const m=new RegExp('^'+prefix+suffix+'$').exec(path);
  if(m){const [,organizationId,groupId,applicationId,visitId,stepInstanceId,submissionId,fieldId,id,sessionId,part]=m;
   return {kind,method,scope:{organizationId,groupId,applicationId,visitId,stepInstanceId,submissionId,fieldId},id,sessionId,partNumber:part===undefined?undefined:Number(part)};
  }
 }
 return undefined;
}
export function planWorkflowMultipartEndpoint(request:Request){
 const u=new URL(request.url),route=workflowMultipartRoute(u.pathname),h=request.headers;
 if(!route||u.search||request.method!==route.method||h.has('expect')||h.has('content-encoding')||h.has('transfer-encoding'))return bad();
 const scope={...route.scope,visitRevision:revision(h,'x-talaworks-visit-revision'),stepRevision:revision(h,'x-talaworks-step-revision'),submissionRevision:revision(h,'x-talaworks-submission-revision')};
 const q=parseWorkflowTransferRequest({scope,reservationId:route.id});
 if(route.kind==='multipartPart'){
  if(!route.sessionId||!route.partNumber||h.get('content-type')!=='application/octet-stream'||!request.body)return bad();
  const raw=h.get('content-length');if(raw===null||!/^[1-9][0-9]{0,9}$/.test(raw))return bad();
  const length=Number(raw);if(length>8388608)throw new ApiError(413,'REQUEST_TOO_LARGE');
  const headers=new Headers();for(const k of [...WORKFLOW_TRANSFER_HEADERS,'origin']){const v=h.get(k);if(v!==null)headers.set(k,v);}
  return {kind:'multipartPart' as const,request:q,sessionId:route.sessionId,partNumber:route.partNumber,body:{kind:'binary' as const,length,max:length,headers}};
 }
 if(request.body||h.has('content-type')||!['0',null].includes(h.get('content-length')))return bad();
 if(route.kind==='multipartBegin')return {kind:'multipartBegin' as const,request:q};
 if(!route.sessionId)return bad();
 return {kind:route.kind,request:q,sessionId:route.sessionId};
}
function ordinaryWorkflowAttachmentRoute(path:string){
 const transfer=workflowTransferRoute(path);
 if(transfer)return {kind:'transfer' as const,method:'POST',scope:transfer.scope,id:transfer.reservationId};
 for(const [kind,method,suffix] of endpointPatterns){
  const m=new RegExp('^'+prefix+suffix+'$').exec(path);
  if(m){const [,organizationId,groupId,applicationId,visitId,stepInstanceId,submissionId,fieldId,id]=m;return {kind,method,scope:{organizationId,groupId,applicationId,visitId,stepInstanceId,submissionId,fieldId},id};}
 }
 return undefined;
}
export function workflowAttachmentRoute(path:string){return workflowMultipartRoute(path)??ordinaryWorkflowAttachmentRoute(path);}
export const WORKFLOW_ENDPOINT_HEADERS=Object.freeze([...WORKFLOW_TRANSFER_HEADERS,'x-talaworks-access','x-talaworks-history','x-talaworks-page-limit','x-talaworks-page-after']);
export function planWorkflowEndpoint(request:Request){
 const u=new URL(request.url),route=ordinaryWorkflowAttachmentRoute(u.pathname),h=request.headers;
 if(!route||route.kind==='transfer'||u.search||request.method!==route.method||h.has('expect')||h.has('content-encoding')||h.has('transfer-encoding'))return bad();
 const submissionRevision=revision(h,'x-talaworks-submission-revision');
 const headers=new Headers();for(const k of [...WORKFLOW_ENDPOINT_HEADERS,'origin']){const v=h.get(k);if(v!==null)headers.set(k,v);}
 if(route.kind==='reserve'||route.kind==='receipt'||route.kind==='cancel'||route.kind==='reservationPage'||route.kind==='detach'){
  const scope={...route.scope,visitRevision:revision(h,'x-talaworks-visit-revision'),stepRevision:revision(h,'x-talaworks-step-revision'),submissionRevision};
  if(route.kind==='reservationPage'){
   if(request.body||h.has('content-type')||!['0',null].includes(h.get('content-length')))return bad();
   const limit=revision(h,'x-talaworks-page-limit'),after=h.get('x-talaworks-page-after');
   if(limit>50||after!==null&&!new RegExp('^'+uuid+'$').test(after))return bad();
   return {kind:'reservationPage' as const,scope,limit,after};
  }
  if(route.kind==='cancel'||route.kind==='detach'){
   const raw=h.get('content-length');if(raw===null||!/^[1-9][0-9]{0,9}$/.test(raw)||!request.body)return bad();
   const length=Number(raw);if(length>128)throw new ApiError(413,'REQUEST_TOO_LARGE');
   if(h.get('content-type')!=='application/json')throw new ApiError(415,'JSON_REQUIRED');
   return {kind:route.kind,scope,id:route.id!,body:{kind:'json' as const,length,max:length,headers}};
  }
  if(route.kind==='reserve'){
   const raw=h.get('content-length');if(raw===null||!/^[1-9][0-9]{0,9}$/.test(raw)||!request.body)return bad();
   const length=Number(raw);if(length>4096)throw new ApiError(413,'REQUEST_TOO_LARGE');
   if(h.get('content-type')!=='application/json')throw new ApiError(415,'JSON_REQUIRED');
   return {kind:'reserve' as const,scope,body:{kind:'json' as const,length,max:length,headers}};
  }
  if(request.body||h.has('content-type')||!['0',null].includes(h.get('content-length')))return bad();
  return {kind:'receipt' as const,request:parseWorkflowTransferRequest({scope,reservationId:route.id})};
 }
 if(request.body||h.has('content-type')||!['0',null].includes(h.get('content-length')))return bad();
 const access=h.get('x-talaworks-access'),history=h.get('x-talaworks-history');
 if((access!=='applicant'&&access!=='staff')||(history!=='true'&&history!=='false'))return bad();
 const scope={...route.scope,submissionRevision,access,history:history==='true'};
 if(route.kind==='page'){
  const limit=revision(h,'x-talaworks-page-limit'),after=h.get('x-talaworks-page-after');
  if(limit>50||after!==null&&!new RegExp('^'+uuid+'$').test(after))return bad();
  return {kind:'page' as const,scope,after,limit};
 }
 return {kind:'download' as const,scope,id:route.id!};
}
const operationByRoute:Record<WorkflowRouteKind,readonly string[]>={transfer:['resolveDestination','claim','spend','observe','storedTarget','publish'],reserve:['reserve'],cancel:['cancel'],detach:['detach'],reservationPage:['reservationPage'],receipt:['receiptLookup'],page:['page'],download:['downloadTarget'],
 multipartBegin:['resolveDestination','multipartDiscover','multipartClaim','multipartWork','multipartSpend','multipartObserve'],
 multipartStatus:['resolveDestination','multipartWork'],
 multipartPart:['resolveDestination','multipartWork','multipartSpend','multipartObserve'],
 multipartFinish:['resolveDestination','multipartWork','multipartSpend','multipartObserve'],
 multipartCommit:['resolveDestination','multipartWork','multipartStoredTarget','multipartPublish']};
export function workflowOutboundResponseLimit(project:string,lane:StorageOutboundLane,input:unknown,init:RequestInit|undefined,kind:WorkflowRouteKind='transfer'){
 if(typeof input!=='string'||!init||init.cache!=='no-store'||!['manual','error'].includes(init.redirect??''))return fail();
 const u=new URL(input),method=init.method??'GET',p=u.pathname.split('/');
 if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash||method==='GET'&&init.body!=null)return fail();
 if(lane==='user-storage'){
  if(u.origin!==project||u.pathname!=='/rest/v1/rpc/'+WORKFLOW_PRIVATE_RPC||u.search||method!=='POST'||typeof init.body!=='string'||new TextEncoder().encode(init.body).byteLength>65536)return fail();
  const v=JSON.parse(init.body);
  if(!v||Object.keys(v).sort().join(',')!=='p_envelope,p_operation,p_signature'||typeof v.p_operation!=='string'||!v.p_operation.startsWith('workflow.')||
   !Object.hasOwn(WORKFLOW_SIGNED_FIELDS,v.p_operation.slice(9))||!operationByRoute[kind].includes(v.p_operation.slice(9))||typeof v.p_envelope!=='string'||new TextEncoder().encode(v.p_envelope).byteLength>16384||
   typeof v.p_signature!=='string'||!/^[a-f0-9]{64}$/.test(v.p_signature))return fail();
  return 65536;
 }
 if(lane!=='provider'||!['transfer','download','multipartBegin','multipartPart','multipartFinish','multipartCommit'].includes(kind))return fail();
 const multipartWrite=kind==='multipartBegin'||kind==='multipartPart'||kind==='multipartFinish';
 if(method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search)return 65536;
 if(['transfer','download','multipartCommit'].includes(kind)&&method==='GET'&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
 [...u.searchParams.keys()].join(',')==='fileId'&&opaque.test(u.searchParams.get('fileId')??''))return kind==='transfer'?WORKFLOW_SINGLE_LIMIT:10485760;
 if(method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&!u.search&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&
 (p[3]==='b2_list_buckets'||kind==='transfer'&&p[3]==='b2_get_upload_url')&&typeof init.body==='string'&&new TextEncoder().encode(init.body).byteLength<=65536)return 65536;
 if(multipartWrite&&method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&!u.search&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&typeof init.body==='string'&&new TextEncoder().encode(init.body).byteLength<=65536){
  const allowed=['b2_list_unfinished_large_files','b2_list_file_versions',...(kind==='multipartBegin'?['b2_start_large_file']:kind==='multipartPart'?['b2_list_parts','b2_get_upload_part_url']:['b2_list_parts','b2_finish_large_file'])];
  if(allowed.includes(p[3]))return 65536;
 }
 if(kind==='multipartPart'&&method==='POST'&&/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)&&!u.search&&p.length===6&&p[1]==='b2api'&&p[2]==='v4'&&p[3]==='b2_upload_part'&&opaque.test(p[4])&&opaque.test(p[5])&&init.body instanceof Uint8Array&&init.body.byteLength>=1&&init.body.byteLength<=8388608)return 65536;
 if(kind==='transfer'&&method==='POST'&&/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)&&p[1]==='b2api'&&p[2]==='v4'&&p[3]==='b2_upload_file'&&
 init.body instanceof Uint8Array&&init.body.byteLength>=1&&init.body.byteLength<=WORKFLOW_SINGLE_LIMIT){
  if(p.length===6&&!u.search&&opaque.test(p[4])&&opaque.test(p[5]))return 65536;
  if(p.length===4&&[...u.searchParams.keys()].sort().join(',')==='bucket,cvt'&&opaque.test(u.searchParams.get('bucket')??'')&&opaque.test(u.searchParams.get('cvt')??''))return 65536;
 }
 return fail();
}
