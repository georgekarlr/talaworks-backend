import {createHmac,randomUUID} from 'node:crypto';
import {managedKey,matchesManagedBucket} from '../storage/managed-application-key.ts';
import {documentRemovalStore} from '../storage/b2-private-store.ts';
import {normalizeIdentityPost} from './json-request.ts';

type Environment=Record<string,string>&{TALAWORKS_STORAGE_RATE_LIMITER:{limit(x:{key:string}):Promise<{success:boolean}>}};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(v);
export async function documentEdits(request:Request,env:Environment,http=fetch){
 const headers=new Headers({'cache-control':'no-store',vary:'Origin','x-content-type-options':'nosniff'});
 const error=(status:number,code:string)=>Response.json({error:code},{status,headers});
 const url=new URL(request.url),origin=request.headers.get('origin');
 if(!origin||origin!==env.FRONTEND_ORIGIN||url.href!=='https://talaworks-api.ceintelly.com/api/v1/document-edit')return error(403,'ACCESS_DENIED');
 headers.set('access-control-allow-origin',origin);
 if(request.method==='OPTIONS'&&request.headers.get('access-control-request-method')==='POST'){
  headers.set('access-control-allow-methods','POST');
  headers.set('access-control-allow-headers','authorization,content-type,x-talaworks-contract');
  return new Response(null,{status:204,headers});
 }
 if(request.method!=='POST')return error(405,'METHOD_NOT_ALLOWED');
 const token=request.headers.get('authorization');
 if(!token||!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(token))return error(401,'SIGN_IN_REQUIRED');
 const invalid=()=>error(400,'INVALID_REQUEST');
 try{
  const ip=request.headers.get('cf-connecting-ip'),key=managedKey(env);
  if(env.TALAWORKS_GROUP_STORAGE_RELEASE!=='guided-v1'||!ip||!key||['API','PUBLIC_API','ATTACHMENT_PLANNING','DATA_INTAKE','DATA_PROCESSING'].some(k=>env['TALAWORKS_WORKER_'+k+'_REVIEWED']!=='true')||
    !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(env.SUPABASE_URL)||!env.SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_')||
    !/^[a-f0-9]{64}$/.test(env.TALAWORKS_OWNER_FILE_PROOF))throw Error();
  if(request.headers.get('x-talaworks-contract')!=='2026-11-30.v1')return invalid();
  if(!(await env.TALAWORKS_STORAGE_RATE_LIMITER.limit({key:'document-edit:'+ip})).success)return error(429,'TRY_AGAIN_LATER');
  const body=await normalizeIdentityPost(request);
  if('status' in body)return invalid();
  const input=await body.request.json().catch(()=>null);
  if(!input||Object.keys(input).sort().join(',')!=='action,attachmentId,confirm,groupId,organizationId,revision,submissionId')return invalid();
  const {organizationId,groupId,submissionId,attachmentId,revision,action,confirm}=input;
  if(![organizationId,groupId,submissionId,attachmentId].every(id)||!Number.isSafeInteger(revision)||revision<1||
     confirm!==true||!['remove','replace','resume','cancel'].includes(action))return invalid();
  const {sub:actor,session_id:session}=JSON.parse(Buffer.from(token.split('.')[1],'base64url').toString());
  if(!id(actor)||!id(session))return error(401,'SIGN_IN_REQUIRED');
  async function rpc(op:string,version:number,digest?:string){
   const p_body=JSON.stringify({organizationId,groupId,submissionId,attachmentId,confirm,actor,session,action:op,
    revision:version,digest,nonce:randomUUID(),expires:Math.floor(Date.now()/1000)+40});
   const p_mac=createHmac('sha256',Buffer.from(env.TALAWORKS_OWNER_FILE_PROOF,'hex')).update('application-document-v1\n'+p_body).digest('hex');
   const r=await http(env.SUPABASE_URL+'/rest/v1/rpc/tw_document_edit_v1',{
    method:'POST',redirect:'manual',cache:'no-store',signal:AbortSignal.timeout(10000),
    headers:{authorization:token!,apikey:env.SUPABASE_PUBLISHABLE_KEY,'content-type':'application/json'},
    body:JSON.stringify({p_body,p_mac})});
   if(r.status===401||r.status===403)throw r.status;
   const data=await r.json();
   if(r.status!==200)throw data?.code==='42501'?403:409;
   return data;
  }
  const target=await rpc(action,revision);
  if(action==='replace'&&target.status==='prepared'&&id(target.key))return Response.json({status:'prepared',key:target.key},{headers});
  if(action==='cancel'&&target.status==='cancelled')return Response.json({status:'cancelled'},{headers});
  if(!['remove','resume'].includes(action)||target.status!=='pending'||target.revision!==revision+Number(action==='remove')||
     !id(target.destinationId)||!id(target.objectId)||!id(target.reservationId)||!id(target.job)||!/^[a-f0-9]{64}$/.test(target.digest)||
     !matchesManagedBucket(target.accountId,target.bucketId,'talaworks-production',env.TALAWORKS_B2_BUCKET_PIN))throw Error();
  const {objectId,destinationId,generation}=target;
  const store=documentRemovalStore({...key,destinationId,bucketId:target.bucketId,expectedAccountId:target.accountId,prefix:'org-'+organizationId+'/'},http);
  const absent=await store.removeAndVerifyAbsent({objectId,destinationId,generation,reservationId:target.reservationId,cleanupKey:target.job},AbortSignal.timeout(42000));
  if(absent!=='verified_absent')return Response.json({status:'pending'},{headers});
  const done=await rpc('finish',target.revision,target.digest);
  if(done.status!=='released')throw Error();
  return Response.json({status:'released'},{headers});
 }catch(e){
  if(e===401)return error(401,'SIGN_IN_REQUIRED');
  if(e===403)return error(403,'ACCESS_DENIED');
  if(e===409)return error(409,'CONFLICT_REFRESH_AND_RETRY');
  return error(503,'SERVICE_UNAVAILABLE');
 }
}
