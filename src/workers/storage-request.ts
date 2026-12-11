// Storage-specific admission: validate framing before user/provider calls;
// buffer only after verified admission. No user-supplied provider metadata.
import {MAX_IDENTITY_BODY} from './json-request.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {draftPageRequest} from '../http/draft-attachment-page.ts';
import {attachmentPageRequest} from '../http/attachment-page.ts';
import {staffPageRequest} from '../http/staff-output-page.ts';
import type {StorageRoute} from './storage-routes.ts';
import {ApiError} from '../http/gateway.ts';
const bad=():never=>{throw new ApiError(400,'INVALID_REQUEST');};
const large=():never=>{throw new ApiError(413,'REQUEST_TOO_LARGE');};
const baseHeaders=['authorization','origin','x-talaworks-contract'];
const revHeader='x-talaworks-draft-revision',caseHeader='x-talaworks-case-revision',numberHeader='x-talaworks-part-number',offsetHeader='x-talaworks-part-offset';
export function storageAllowedHeaders(route:StorageRoute,method:string){
 const headers=[...baseHeaders.filter(x=>x!=='origin')];
 if(method==='POST'&&route.framing!=='empty')headers.push('content-type');
 if(method==='POST'&&(route.framing==='binary'||route.framing==='empty'))headers.push(revHeader);
 if(method==='POST'&&['multipart','staffMultipart'].includes(route.feature)){
  headers.push(caseHeader);if(route.framing==='binary')headers.push(numberHeader,offsetHeader);
 }
 return headers;
}
function number(headers:Headers,key:string,min:number,max:number){
 const v=headers.get(key);
 if(v===null||! /^(0|[1-9][0-9]{0,9})$/.test(v)||Number(v)<min||Number(v)>max)return bad();
 return Number(v);
}
export function validateStorageQuery(url:URL,route:StorageRoute){
 if(url.search.length>512)return bad();
 if(route.query==='none'){if(url.search)return bad();return;}
 const submission=url.pathname.split('/')[4];
 if(route.query==='draftPage')draftPageRequest(submission,url.searchParams);
 else if(route.query==='staffPage')staffPageRequest(submission,url.searchParams);
 else attachmentPageRequest(submission,url.searchParams);
}
type BodyPlan={kind:'none'|'empty'|'json'|'binary';length:number|null;max:number;headers:Headers};
export function planStorageBody(request:Request,route:StorageRoute):BodyPlan{
 const h=request.headers,method=request.method;
 if(h.has('expect')||h.has('content-encoding'))return bad();
 const allowed=storageAllowedHeaders(route,method);
 const headers=new Headers();
 for(const name of [...allowed,'origin']){const v=h.get(name);if(v!==null)headers.set(name,v);}
 for(const name of [revHeader,caseHeader,numberHeader,offsetHeader])if(h.has(name)&&!allowed.includes(name))return bad();
 const raw=h.get('content-length');
 if(raw!==null&&! /^(0|[1-9][0-9]{0,9})$/.test(raw))return bad();
 const length=raw===null?null:Number(raw);
 const kind=method==='GET'?'none':route.framing;
 // workerd has already parsed edge HTTP framing. Like the existing JSON
 // admission path, accept chunked JSON only without a competing length;
 // bound decoded bytes and reconstruct a fixed-length request. Never accept
 // chunked binary, empty multipart or GET requests.
 const transfer=h.get('transfer-encoding');
 if(transfer!==null&&(kind!=='json'||transfer.toLowerCase()!=='chunked'||length!==null))return bad();
 if(kind==='none'){
  if(method!=='GET'||request.body||length!==null&&length!==0)return bad();
  return {kind,length:0,max:0,headers};
 }
 const multipart=['multipart','staffMultipart'].includes(route.feature);
 if(kind==='binary'||kind==='empty'){
  const revision=number(h,revHeader,1,2147483646);
  if(multipart){const c=number(h,caseHeader,1,2147483646);if(route.feature==='multipart'&&c!==revision)return bad();}
 }
 if(kind==='empty'){
  if(length!==null&&length!==0||h.has('content-type'))return bad();
  return {kind,length:0,max:0,headers};
 }
 if(kind==='binary'){
  if(h.get('content-type')!=='application/octet-stream')throw new ApiError(415,'BINARY_REQUIRED');
  if(length===null||length<1||!request.body)return bad();
  if(length>MAX_STAGED_BYTES)return large();
  if(multipart){number(h,numberHeader,1,10000);const offset=number(h,offsetHeader,0,MAX_STAGED_BYTES-1);if(offset+length>MAX_STAGED_BYTES)return bad();}
  return {kind,length,max:length,headers};
 }
 if(kind!=='json')return bad();
 if(h.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')throw new ApiError(415,'JSON_REQUIRED');
 if(length!==null&&length>MAX_IDENTITY_BODY)return large();
 return {kind,length,max:length??MAX_IDENTITY_BODY,headers};
}
async function collect(request:Request,plan:BodyPlan,deadline:AbortSignal){
 if(deadline.aborted||request.signal.aborted)return bad();
 if(!request.body){if(plan.length!==null&&plan.length!==0)return bad();return new Uint8Array();}
 const reader=request.body.getReader(),buffer=new Uint8Array(plan.max);let used=0,done=false;
 let rejectAbort:()=>void=()=>{};
 const abort=new Promise<never>((_,reject)=>{rejectAbort=()=>reject(new ApiError(400,'INVALID_REQUEST'));});
 deadline.addEventListener('abort',rejectAbort,{once:true});request.signal.addEventListener('abort',rejectAbort,{once:true});
 try{
  if(deadline.aborted||request.signal.aborted)return bad();
  for(let n=0;n<65536;n++){
   const chunk=await Promise.race([reader.read(),abort]);
   if(chunk.done){done=true;break;}
   if(chunk.value.byteLength>buffer.length-used){if(plan.kind==='json'&&plan.length===null)return large();return bad();}
   buffer.set(chunk.value,used);used+=chunk.value.byteLength;
  }
  if(!done||deadline.aborted||request.signal.aborted||plan.length!==null&&used!==plan.length)return bad();
  return used===buffer.length?buffer:buffer.slice(0,used);
 }finally{
  deadline.removeEventListener('abort',rejectAbort);request.signal.removeEventListener('abort',rejectAbort);
  if(!done)void reader.cancel().catch(()=>{});
  reader.releaseLock();
 }
}
export async function normalizeStorageRequest(request:Request,plan:BodyPlan,deadline=AbortSignal.timeout(45000),operationSignal?:AbortSignal){
 if(operationSignal?.aborted)return bad();
 const signal=operationSignal?{signal:operationSignal}:{};
 if(plan.kind==='none')return new Request(request.url,{method:'GET',headers:plan.headers,redirect:'manual',...signal});
 const bytes=await collect(request,plan,operationSignal?AbortSignal.any([deadline,operationSignal]):deadline);
 plan.headers.set('content-length',String(bytes.length));
 // Use a fixed-size body, not a forwarded stream or a claimed framing header.
 return new Request(request.url,{method:'POST',headers:plan.headers,body:bytes,redirect:'manual',...signal});
}
