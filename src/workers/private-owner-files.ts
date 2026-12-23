import {createHash,createHmac,randomUUID} from 'node:crypto';
import {ownerStore} from '../storage/b2-private-store.ts';
import {managedKey,matchesManagedBucket} from '../storage/managed-application-key.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {normalizeIdentityPost} from './json-request.ts';
const formats={
 pdf:'application/pdf',png:'image/png',jpg:'image/jpeg',webp:'image/webp',txt:'text/plain',csv:'text/csv',
 docx:'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
 xlsx:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
 pptx:'application/vnd.openxmlformats-officedocument.presentationml.presentation'
} as const;
const uuid=(id:unknown):id is string=>typeof id==='string'&&/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(id);
const sha=(data:Uint8Array)=>createHash('sha256').update(data).digest('hex');
type Env=Record<string,string>&{TALAWORKS_STORAGE_RATE_LIMITER:{limit(x:{key:string}):Promise<{success:boolean}>}};
class Denied extends Error{ readonly status:number;readonly code:string;constructor(status:number,code:string){super(code);this.status=status;this.code=code;} }
function invalid():never{throw new Denied(400,'INVALID_REQUEST');}
function session(bearer:string){
 try{
  const claims=JSON.parse(Buffer.from(bearer.split('.')[1],'base64url').toString());
  if(uuid(claims.sub)&&uuid(claims.session_id))return {actor:claims.sub,session:claims.session_id};
 }catch{}
 throw new Denied(401,'SIGN_IN_REQUIRED');
}
// PostgREST independently validates the bearer. Only the server can sign a state transition.
function ownerRpc(env:Env,http:typeof fetch,bearer:string,organizationId:string){
 const ids=session(bearer);
 return async(op:string,args:Record<string,unknown>={})=>{
  const body=JSON.stringify({...ids,organizationId,op,...args,nonce:randomUUID(),expires:Math.floor(Date.now()/1000)+40});
  const mac=createHmac('sha256',Buffer.from(env.TALAWORKS_OWNER_FILE_PROOF,'hex')).update('owner-files-v1\n'+body).digest('hex');
  const res=await http(env.SUPABASE_URL+'/rest/v1/rpc/tw_personal_storage',{
   method:'POST',redirect:'manual',cache:'no-store',signal:AbortSignal.timeout(10000),
   headers:{authorization:bearer,apikey:env.SUPABASE_PUBLISHABLE_KEY,'content-type':'application/json'},
   body:JSON.stringify({p_body:body,p_mac:mac})});
  const record=await res.json() as Record<string,any>;
  if(res.status!==200){
   if(res.status===401)throw new Denied(401,'SIGN_IN_REQUIRED');
   if(record?.code==='42501')throw new Denied(403,'ACCESS_DENIED');
   if(record?.code==='23514')throw new Denied(409,'CAPACITY_EXCEEDED');
   if(record?.code==='40001')throw new Denied(409,'CONFLICT_REFRESH_AND_RETRY');
   throw Error();
  }
  if(!record||typeof record!=='object'||Array.isArray(record))throw Error();
  return record;
 };
}
async function payload(request:Request){
 const size=Number(request.headers.get('content-length'));
 if(!request.body||!Number.isSafeInteger(size)||size<1||size>MAX_STAGED_BYTES||request.headers.has('content-encoding'))invalid();
 const reader=request.body.getReader(),bytes=Buffer.alloc(size);
 let offset=0;
 try{
  for(;;){
   const {done,value}=await reader.read();if(done)break;
   if(value.length>size-offset)invalid();
   bytes.set(value,offset);offset+=value.length;
  }
  if(offset!==size)invalid();
  return bytes;
 }finally{reader.releaseLock();}
}

export async function privateOwnerFiles(request:Request,env:Env,http=fetch){
 const headers=new Headers({'cache-control':'no-store',vary:'Origin','x-content-type-options':'nosniff'});
 const error=(status:number,code:string)=>Response.json({error:code},{status,headers});
 const url=new URL(request.url),origin=request.headers.get('origin');
 if(!origin||origin!==env.FRONTEND_ORIGIN||url.origin!=='https://talaworks-api.ceintelly.com'||url.search)return error(403,'ACCESS_DENIED');
 headers.set('access-control-allow-origin',origin);
 if(request.method==='OPTIONS'&&request.headers.get('access-control-request-method')==='POST'){
  headers.set('access-control-allow-methods','POST');
  headers.set('access-control-allow-headers','authorization,content-type,x-talaworks-contract,x-tala-organization,x-tala-format');
  return new Response(null,{status:204,headers});
 }
 if(request.method!=='POST')return error(405,'METHOD_NOT_ALLOWED');
 try{
  const key=managedKey(env),ip=request.headers.get('cf-connecting-ip');
  if(!ip||!key||env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(env.SUPABASE_URL)||
     !env.SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_')||! /^[a-f0-9]{64}$/.test(env.TALAWORKS_OWNER_FILE_PROOF))throw Error();
  const token=request.headers.get('authorization');
  if(!token||!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(token))return error(401,'SIGN_IN_REQUIRED');
  if(request.headers.get('x-talaworks-contract')!=='2026-11-30.v1')invalid();
  if(!(await env.TALAWORKS_STORAGE_RATE_LIMITER.limit({key:'owner-files:'+ip})).success)return error(429,'TRY_AGAIN_LATER');
  const upload=request.headers.get('content-type')==='application/octet-stream';
  let cmd:any;
  if(upload)cmd={action:'reserve',organizationId:request.headers.get('x-tala-organization'),kind:request.headers.get('x-tala-format')};
  else{
   const result=await normalizeIdentityPost(request);
   if('status' in result)invalid();
   cmd=await result.request.json().catch(()=>null);
  }
  if(!uuid(cmd?.organizationId))invalid();
  const {organizationId,action,id,kind}=cmd,call=ownerRpc(env,http,token,organizationId);
  if(action==='list'){
   if(cmd.before!==undefined&&!uuid(cmd.before))invalid();
   const list=await call('list',{before:cmd.before});
   if(list.organizationId!==organizationId||!Array.isArray(list.files))throw Error();
   return Response.json(list,{headers});
  }
  if(upload){if(typeof kind!=='string'||!Object.hasOwn(formats,kind))invalid();}
  else if(!uuid(id)||!['delete','download','recover'].includes(action)||action==='delete'&&cmd.confirm!==true)invalid();
  const bytes=upload?await payload(request):null;
  const target=bytes?await call('reserve',{kind,bytes:bytes.length,digest:sha(bytes)}):await call(action,{id,confirm:action==='delete'});
  if(!uuid(target.id)||(!upload&&target.id!==id)||target.organizationId!==organizationId||
    !matchesManagedBucket(target.accountId,target.bucketId,'talaworks-production',env.TALAWORKS_B2_BUCKET_PIN)||
    !Number.isInteger(target.bytes)||target.bytes<1||target.bytes>MAX_STAGED_BYTES||!Object.hasOwn(formats,target.kind))throw Error();
  const store=ownerStore({...key,expectedAccountId:target.accountId,bucketId:target.bucketId,destinationId:organizationId},http);
  const objectId=target.id,signal=AbortSignal.timeout(55000);
  const finish=async(op:string,status:string,generation?:string)=>{
   const result=await call(op,{id:objectId,generation});
   if(result.status!==status)throw Error();
   return Response.json({organizationId,id:objectId,status},{headers});
  };
  let generation=target.generation;
  if(action==='delete'){
   if(await store.removeAndVerifyAbsent({destinationId:organizationId,objectId,generation,reservationId:objectId,cleanupKey:objectId},signal)!=='verified_absent')throw Error();
   return await finish('finish','removed',generation);
  }
  if(action==='recover'){
   generation=await store.recoverVersion(objectId,signal);
   if(generation===null)return await finish('vacant','removed');
  }
  if(bytes){
   const mime=formats[kind as keyof typeof formats];
   generation=(await store.put({objectId,expectedBytes:target.bytes,expectedSha256:target.digest,expectedMime:mime,
    allowedMimeTypes:[mime],expiresAt:Date.now()+50000},bytes,signal)).generation;
  }
  if(!generation)throw Error();
  const reader=store.reader({objectId,generation}),body=Buffer.alloc(target.bytes);let offset=0;
  for await(const chunk of reader.read(objectId,target.bytes,signal)){body.set(chunk,offset);offset+=chunk.length;}
  if(offset!==target.bytes||sha(body)!==target.digest)throw Error();
  if(action!=='download')return await finish('store','stored',generation);
  headers.set('content-type','application/octet-stream');headers.set('content-disposition','attachment');
  return new Response(body,{headers});
 }catch(e){return e instanceof Denied?error(e.status,e.code):error(503,'SERVICE_UNAVAILABLE');}
}
