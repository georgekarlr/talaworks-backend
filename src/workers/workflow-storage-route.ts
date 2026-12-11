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
const pattern=new RegExp('^/api/v1/organizations/'+uuid+'/group-directory/'+uuid+'/workflow-applications/'+uuid+'/visits/'+uuid+'/steps/'+uuid+'/submissions/'+uuid+'/fields/'+uuid+'/attachment-reservations/'+uuid+'/transfer$');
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
export function workflowOutboundResponseLimit(project:string,lane:StorageOutboundLane,input:unknown,init:RequestInit|undefined){
 if(typeof input!=='string'||!init||init.cache!=='no-store'||!['manual','error'].includes(init.redirect??''))return fail();
 const u=new URL(input),method=init.method??'GET',p=u.pathname.split('/');
 if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash||method==='GET'&&init.body!=null)return fail();
 if(lane==='user-storage'){
  if(u.origin!==project||u.pathname!=='/rest/v1/rpc/'+WORKFLOW_PRIVATE_RPC||u.search||method!=='POST'||typeof init.body!=='string'||new TextEncoder().encode(init.body).byteLength>65536)return fail();
  const v=JSON.parse(init.body);
  if(!v||Object.keys(v).sort().join(',')!=='p_envelope,p_operation,p_signature'||typeof v.p_operation!=='string'||!v.p_operation.startsWith('workflow.')||
   !Object.hasOwn(WORKFLOW_SIGNED_FIELDS,v.p_operation.slice(9))||typeof v.p_envelope!=='string'||new TextEncoder().encode(v.p_envelope).byteLength>16384||
   typeof v.p_signature!=='string'||!/^[a-f0-9]{64}$/.test(v.p_signature))return fail();
  return 65536;
 }
 if(lane!=='provider')return fail();
 if(method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search)return 65536;
 if(method==='GET'&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
 [...u.searchParams.keys()].join(',')==='fileId'&&opaque.test(u.searchParams.get('fileId')??''))return WORKFLOW_SINGLE_LIMIT;
 if(method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&!u.search&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&
 ['b2_list_buckets','b2_get_upload_url'].includes(p[3])&&typeof init.body==='string'&&new TextEncoder().encode(init.body).byteLength<=65536)return 65536;
 if(method==='POST'&&/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)&&p[1]==='b2api'&&p[2]==='v4'&&p[3]==='b2_upload_file'&&
 init.body instanceof Uint8Array&&init.body.byteLength>=1&&init.body.byteLength<=WORKFLOW_SINGLE_LIMIT){
  if(p.length===6&&!u.search&&opaque.test(p[4])&&opaque.test(p[5]))return 65536;
  if(p.length===4&&[...u.searchParams.keys()].sort().join(',')==='bucket,cvt'&&opaque.test(u.searchParams.get('bucket')??'')&&opaque.test(u.searchParams.get('cvt')??''))return 65536;
 }
 return fail();
}
