// Option B durable request concurrency: private binding and revocable
// per-request outbound transports. Canonical SQL retains all mutation and
// physical quota holds independently. Not a remote termination verifier.
import {randomUUID} from 'node:crypto';
import {AdmissionBusy} from './admission-lifecycle.ts';
import type {StorageEdgeAdmission} from './storage-edge-admission.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import {hostedStorageAdmission} from './storage-routes.ts';
import {collectStorageResponse,MAX_STORAGE_JSON_RESPONSE} from './storage-response.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
export type CanonicalRequestAdmissionBinding=Readonly<{authorityId:string;fetch:(request:Request)=>Promise<Response>}>;
// Free-plan external subrequest ceiling is 50. Reserve ten for initial
// authentication and platform overhead; no assertion of CPU/memory fit.
export const CANONICAL_OUTBOUND_CALL_LIMIT=40;
type Lane='identity'|'machine'|'provider';
const fail=():never=>{throw Error('CANONICAL_REQUEST_ADMISSION_UNAVAILABLE');};
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const exact=(v:unknown,k:string)=>!!v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).sort().join(',')===k;
const same=(a:VerifiedActor,b:VerifiedActor)=>a?.principalId===b.principalId&&a?.sessionId===b.sessionId;
const leaseKeys='expiresAt,fence,kind,leaseId,phase,principalId,sessionId';
const ordinary=new Set(['tw_c2_session','tw_d2_my_attachment_page','tw_d2_my_attachment_status','tw_d2_submitted_attachment_page','tw_d2_request_attachment_removal']);
const machine=new Set([
 'tw_attachment_http_reserve','tw_attachment_http_read_target','tw_attachment_http_output_reserve','tw_attachment_http_file_control',
 'tw_attachment_http_file_open','tw_attachment_http_file_form','tw_attachment_http_file_create','tw_attachment_http_file_command',
 'tw_attachment_http_staff_output_page','tw_attachment_http_staff_output_command','tw_attachment_http_released_output_page','tw_attachment_http_released_output_target',
 'tw_attachment_http_v2_claim','tw_attachment_http_v2_spend','tw_attachment_http_v2_observe_single','tw_attachment_http_v2_unknown_single',
 'tw_attachment_http_v2_publish_single','tw_attachment_http_v2_multipart_work','tw_attachment_http_v2_multipart_spend','tw_attachment_http_v2_multipart_observe',
 'tw_attachment_http_v2_multipart_unknown','tw_attachment_http_v2_multipart_publish','tw_attachment_http_v2_receipt','tw_attachment_http_v2_multipart_discover'
]);
function responseLimit(project:string,lane:Lane,input:unknown,init:RequestInit|undefined){
 if(typeof input!=='string'||!init||init.redirect!=='manual'||init.cache!=='no-store')return fail();
 const u=new URL(input),method=init.method??'GET';
 if(u.protocol!=='https:'||u.port||u.username||u.password||u.hash||!['GET','POST'].includes(method))return fail();
 if(lane==='identity'||lane==='machine'){
  if(u.origin!==project)return fail();
  if(lane==='identity'&&method==='GET'&&u.pathname==='/auth/v1/user'&&!u.search)return MAX_STORAGE_JSON_RESPONSE;
  if(lane==='machine'&&method==='GET'&&u.pathname==='/auth/v1/.well-known/jwks.json'&&!u.search)return 32768;
  if(lane==='machine'&&method==='POST'&&u.pathname==='/auth/v1/token'&&['?grant_type=password','?grant_type=refresh_token'].includes(u.search))return 65536;
  if(method==='POST'&&!u.search&&u.pathname.startsWith('/rest/v1/rpc/')&&(lane==='identity'?ordinary:machine).has(u.pathname.slice('/rest/v1/rpc/'.length)))return MAX_STORAGE_JSON_RESPONSE;
  return fail();
 }
 if(u.hostname==='api.backblazeb2.com'&&method==='GET'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search)return 65536;
 if(method==='GET'&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
  [...u.searchParams.keys()].join(',')==='fileId'&&/^[A-Za-z0-9._-]{1,512}$/.test(u.searchParams.get('fileId')??''))return MAX_STAGED_BYTES;
 const p=u.pathname.split('/');
 if(method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&!u.search&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&
 ['b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files','b2_list_parts','b2_get_upload_url','b2_get_upload_part_url','b2_start_large_file','b2_finish_large_file'].includes(p[3]))return 65536;
 if(method==='POST'&&/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)&&p[1]==='b2api'&&p[2]==='v4'){
  const opaque=/^[A-Za-z0-9._-]{1,512}$/;
  if(['b2_upload_file','b2_upload_part'].includes(p[3])&&p.length===6&&!u.search&&opaque.test(p[4])&&opaque.test(p[5]))return 65536;
  if(p[3]==='b2_upload_file'&&p.length===4&&[...u.searchParams.keys()].sort().join(',')==='bucket,cvt'&&opaque.test(u.searchParams.get('bucket')??'')&&opaque.test(u.searchParams.get('cvt')??''))return 65536;
 }
 return fail();
}
type Scope={open:boolean;failed:boolean;pending:number;calls:number;signal:AbortSignal;lease:Readonly<AdmissionLease>};
export function createCanonicalRequestAdmission(binding:CanonicalRequestAdmissionBinding,project:string){
 if(!uuid(binding?.authorityId)||typeof binding?.fetch!=='function'||new URL(project).origin!==project||!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(project))return fail();
 const authorityId=binding.authorityId,call=binding.fetch.bind(binding),scopes=new WeakMap<Readonly<AdmissionLease>,Scope>();
 async function rpc(command:unknown){
  const body=JSON.stringify({version:2,authorityId,command});if(new TextEncoder().encode(body).length>2048)return fail();
  const signal=AbortSignal.timeout(10000);
  const response=await call(new Request('https://canonical-request-admission.internal/transition',{method:'POST',headers:{'content-type':'application/json'},body,signal,redirect:'manual'}));
  if(response.status!==200||response.headers.get('content-type')?.split(';')[0].trim()!=='application/json'||response.headers.has('content-encoding')){void response.body?.cancel().catch(()=>{});return fail();}
  const bytes=await collectStorageResponse(response,2048,null,signal);
  const envelope=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
  if(!exact(envelope,'authorityId,result,version')||envelope.version!==2||envelope.authorityId!==authorityId)return fail();
  return envelope.result;
 }
 function active(raw:unknown,expected:{leaseId:string;principalId:string;sessionId:string;kind:'read'|'write'},prior?:Readonly<AdmissionLease>){
  if(!exact(raw,'code,lease'))return fail();
  const r=raw as {code:unknown;lease:AdmissionLease},l=r.lease,now=Date.now();
  if(r.code!=='active'||!exact(l,leaseKeys)||l.leaseId!==expected.leaseId||!same(l,expected)||l.kind!==expected.kind||l.phase!=='active'||
   !Number.isSafeInteger(l.fence)||l.fence<1||!Number.isSafeInteger(l.expiresAt)||l.expiresAt<=now||l.expiresAt-now>300000||
   prior&&(l.fence!==prior.fence||l.expiresAt!==prior.expiresAt))return fail();
  return Object.freeze({...l});
 }
 function live(s:Scope){if(!s.open||s.failed||s.signal.aborted||Date.now()>=s.lease.expiresAt)return fail();}
 const edge:StorageEdgeAdmission=Object.freeze({async run(kind,pinned,verify,signal,work,route){
  if(!route||hostedStorageAdmission(route.path,route.method)!==kind||!uuid(pinned?.principalId)||!uuid(pinned?.sessionId)||signal.aborted)return fail();
  const actor=Object.freeze({principalId:pinned.principalId,sessionId:pinned.sessionId});
  if(!same(await verify(),actor)||signal.aborted)return fail();
  const ref={...actor,kind,leaseId:randomUUID()};
  let lease:Readonly<AdmissionLease>|undefined,s:Scope|undefined,response:Response|undefined;
  try{
   const raw=await rpc({action:'acquire',...ref});
   if(exact(raw,'code')&&raw.code==='denied')throw new AdmissionBusy();
   lease=active(raw,ref);
   const remaining=lease.expiresAt-Date.now();if(remaining<1||remaining>300000||signal.aborted)return fail();
   const deadline=AbortSignal.any([signal,AbortSignal.timeout(remaining)]);
   s={open:true,failed:false,pending:0,calls:0,signal:deadline,lease};scopes.set(lease,s);
   if(!same(await verify(),actor))return fail();live(s);
   // The edge buffers its response before returning. Close the entire
   // outbound scope before the durable completion acknowledgment.
   response=await work(lease,deadline);
   live(s);s.open=false;scopes.delete(lease);
   if(s.pending!==0||s.failed||deadline.aborted||response.bodyUsed||response.body?.locked)return fail();
   const done=await rpc({action:'complete',lease});
   if(!exact(done,'code')||done.code!=='released'||deadline.aborted)return fail();
   return response;
  }catch(e){
   if(s)s.open=false;if(lease)scopes.delete(lease);
   if(response?.body)void response.body.cancel().catch(()=>{});
   // Lost acquire acknowledgment has no usable lease; its durable slot
   // remains held. No retry, expiry release, renewal or reset.
   if(lease)try{await rpc({action:'quarantine',lease});}catch{}
   if(e instanceof AdmissionBusy&&!lease)throw e;return fail();
  }
 }});
 function transport(lease:Readonly<AdmissionLease>,lane:Lane,http:typeof fetch):typeof fetch{
  const s=scopes.get(lease);
  if(!s||typeof http!=='function'||!['identity','machine','provider'].includes(lane))return fail();
  return async(input,init)=>{
   let response:Response|undefined;
   try{
    live(s);if(s.pending!==0||++s.calls>CANONICAL_OUTBOUND_CALL_LIMIT)return fail();s.pending++;
    const max=responseLimit(project,lane,input,init);
    active(await rpc({action:'observe',lease}),{leaseId:lease.leaseId,principalId:lease.principalId,sessionId:lease.sessionId,kind:lease.kind as 'read'|'write'},lease);
    live(s);
    const deadline=AbortSignal.any([s.signal,...(init?.signal?[init.signal]:[])]);
    if(deadline.aborted)return fail();
    response=await http(input,{...init,signal:deadline,redirect:'manual',cache:'no-store'});
    if(response.status<200||response.status>=300&&response.status<400||response.status>=500||response.headers.has('content-encoding'))return fail();
    const length=response.headers.get('content-length');
    if(length!==null&&(!/^(0|[1-9][0-9]{0,8})$/.test(length)||Number(length)>max))return fail();
    const data=await collectStorageResponse(response,max,length===null?null:Number(length),deadline);
    live(s);if(deadline.aborted)return fail();
    const headers=new Headers(response.headers);headers.set('content-length',String(data.length));
    const result=new Response(response.status===204||response.status===205?null:data,{status:response.status,headers});
    s.pending--;return result;
   }catch{
    // Poison even if the higher-level application catches an I/O error
    // and returns a successful-looking response. No further outbound calls.
    s.failed=true;void response?.body?.cancel().catch(()=>{});return fail();
   }
  };
 }
 return Object.freeze({edge,transport});
}
