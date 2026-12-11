import {createHash} from 'node:crypto';
import {boundedJson,createB2Access,createB2InspectionAccess,type B2Config} from './b2-private-store.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import {validateMultipartGeometry,parsePartIntent,verifyProviderPart,type MultipartGeometry,type PartIntent} from './multipart-contract.ts';
import {StorageUnavailable,type ObjectGeneration} from './private-object-store.ts';

// Private provider adapter only. Call mutations exclusively after a durable
// single-use ledger intent. No HTTP routes, runtime registration or retries.
export type MultipartTarget=MultipartGeometry&{sessionId:string;objectId:string;destinationId:string;sha256:string;expiresAt:number};
export type MultipartProviderRef={objectId:string;providerId:string};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
const digest=/^[a-f0-9]{64}$/;
const fail=():never=>{throw new StorageUnavailable();};
function obj(value:unknown):Record<string,unknown>{
 if(!value||typeof value!=='object'||Array.isArray(value))return fail();
 return value as Record<string,unknown>;
}
function providerId(value:unknown):string{
 if(typeof value!=='string'||!opaque.test(value))return fail();
 return value;
}
function partUrl(value:unknown,id:string){
 if(typeof value!=='string')return fail();
 const u=new URL(value),p=u.pathname.split('/');
 // Accept only the documented native v4 path form, bound to this file ID.
 if(u.protocol!=='https:'||u.port||u.username||u.password||u.search||u.hash||!/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)||
 p.length!==6||p[1]!=='b2api'||p[2]!=='v4'||p[3]!=='b2_upload_part'||p[4]!==id||!opaque.test(p[5]))return fail();
 return u.toString();
}
function createMultipartAdapter(config:B2Config,http:typeof fetch,inspection:boolean){
 const {destinationId,bucketId,objectName,request,authorize}=inspection?createB2InspectionAccess(config,http):createB2Access(config,http,false,true);
 type Authorization=Awaited<ReturnType<typeof authorize>>;
 function target(input:MultipartTarget,signal:AbortSignal,write:boolean){
  if(write&&inspection)return fail();
  const g=validateMultipartGeometry(input);
  // The existing reservation and transport cap remains until all layers are ready.
  if(g.bytes>MAX_STAGED_BYTES||!uuid.test(input.sessionId)||!uuid.test(input.objectId)||input.destinationId!==destinationId||
   !digest.test(input.sha256)||!Number.isSafeInteger(input.expiresAt)||input.expiresAt<1||signal.aborted||write&&Date.now()>=input.expiresAt)return fail();
  return Object.freeze({...input});
 }
 function info(t:MultipartTarget){return {tw_session_id:t.sessionId,tw_sha256:t.sha256};}
 function live(t:MultipartTarget,signal:AbortSignal){if(signal.aborted||Date.now()>=t.expiresAt)return fail();}
 function ref(t:MultipartTarget,r:MultipartProviderRef){
  if(r.objectId!==t.objectId)return fail();
  return {objectId:t.objectId,providerId:providerId(r.providerId)};
 }
 async function post(a:Authorization,method:string,body:Record<string,unknown>,signal:AbortSignal){
  return obj(await boundedJson(await request(a.api+'/b2api/v4/'+method,{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},signal)));
 }
 function fileEvidence(t:MultipartTarget,a:Authorization,raw:unknown,action:'start'|'upload',expectedId?:string){
  const p=obj(raw),metadata=obj(p.fileInfo),expected=info(t);
  const id=providerId(p.fileId);
  if(p.accountId!==a.accountId||p.bucketId!==bucketId||p.fileName!==objectName(t.objectId)||p.action!==action||
   p.contentLength!==(action==='start'?0:t.bytes)||p.contentType!=='application/octet-stream'||p.contentSha1!=='none'||
   expectedId!==undefined&&id!==expectedId||Object.keys(metadata).sort().join(',')!=='tw_session_id,tw_sha256'||
   metadata.tw_session_id!==expected.tw_session_id||metadata.tw_sha256!==expected.tw_sha256)return fail();
  return {objectId:t.objectId,providerId:id};
 }
 async function unfinished(t:MultipartTarget,a:Authorization,signal:AbortSignal){
  const p=await post(a,'b2_list_unfinished_large_files',{bucketId,namePrefix:objectName(t.objectId),maxFileCount:10},signal);
  if(!Array.isArray(p.files)||p.nextFileId!==null||p.files.length>1)return fail();
  return p.files.length===1?fileEvidence(t,a,p.files[0],'start'):null;
 }
 async function versions(t:MultipartTarget,a:Authorization,signal:AbortSignal){
  const p=await post(a,'b2_list_file_versions',{bucketId,prefix:objectName(t.objectId),maxFileCount:10},signal);
  if(!Array.isArray(p.files)||p.nextFileName!==null||p.nextFileId!==null||p.files.length>1)return fail();
  return p.files.map(v=>{
   const row=obj(v);
   if(row.action!=='start'&&row.action!=='upload')return fail();
   return {...fileEvidence(t,a,row,row.action),action:row.action};
  });
 }
 async function requireUnfinished(t:MultipartTarget,a:Authorization,r:MultipartProviderRef,signal:AbortSignal){
  const u=await unfinished(t,a,signal),v=await versions(t,a,signal);
  if(!u||u.providerId!==r.providerId||v.some(x=>x.providerId!==r.providerId||x.action!=='start'))return fail();
 }
 function part(t:MultipartTarget,i:PartIntent){return parsePartIntent(i,t);}
 async function protect<T>(work:()=>Promise<T>):Promise<T>{try{return await work();}catch{return fail();}}
 return {
  destinationId,
  start:(input:MultipartTarget,signal:AbortSignal)=>protect(async()=>{
   const t=target(input,signal,true),a=await authorize(signal);
   if(await unfinished(t,a,signal)||(await versions(t,a,signal)).length!==0)return fail();
   live(t,signal);
   const p=await post(a,'b2_start_large_file',{bucketId,fileName:objectName(t.objectId),contentType:'application/octet-stream',fileInfo:info(t)},signal);
   // Preserve acknowledged evidence even if cancellation follows the write.
   return fileEvidence(t,a,p,'start');
  }),
  reconcileStart:(input:MultipartTarget,signal:AbortSignal)=>protect(async()=>{
   const t=target(input,signal,false),a=await authorize(signal),u=await unfinished(t,a,signal),v=await versions(t,a,signal);
   if(!u||v.some(x=>x.providerId!==u.providerId||x.action!=='start'))return fail();
   return u;
  }),
  uploadPart:(input:MultipartTarget,reference:MultipartProviderRef,intent:PartIntent,source:Uint8Array,signal:AbortSignal)=>protect(async()=>{
   const t=target(input,signal,true),r=ref(t,reference),i=part(t,intent);
   if(!(source instanceof Uint8Array)||source.byteLength!==i.bytes||source.byteLength>MAX_STAGED_BYTES)return fail();
   const bytes=Buffer.from(source);
   if(createHash('sha1').update(bytes).digest('hex')!==i.sha1||createHash('sha256').update(bytes).digest('hex')!==i.sha256)return fail();
   const a=await authorize(signal);
   await requireUnfinished(t,a,r,signal);
   // An existing part is never overwritten, even when it matches the intent.
   const existing=await post(a,'b2_list_parts',{fileId:r.providerId,startPartNumber:i.partNumber,maxPartCount:1},signal);
   if(!Array.isArray(existing.parts)||existing.parts.length!==0||existing.nextPartNumber!==null)return fail();
   const u=await post(a,'b2_get_upload_part_url',{fileId:r.providerId},signal);
   if(u.fileId!==r.providerId||typeof u.authorizationToken!=='string'||!/^[!-~]{1,4096}$/.test(u.authorizationToken))return fail();
   const url=partUrl(u.uploadUrl,r.providerId);
   live(t,signal);
   const result=await boundedJson(await request(url,{method:'POST',headers:{Authorization:u.authorizationToken,'X-Bz-Part-Number':String(i.partNumber),'X-Bz-Content-Sha1':i.sha1,'Content-Length':String(i.bytes),'Content-Type':'application/octet-stream'},body:bytes},signal));
   return verifyProviderPart(result,r.providerId,i);
  }),
  reconcilePart:(input:MultipartTarget,reference:MultipartProviderRef,intent:PartIntent,signal:AbortSignal)=>protect(async()=>{
   const t=target(input,signal,false),r=ref(t,reference),i=part(t,intent),a=await authorize(signal);
   await requireUnfinished(t,a,r,signal);
   const p=await post(a,'b2_list_parts',{fileId:r.providerId,startPartNumber:i.partNumber,maxPartCount:1},signal);
   // No evidence (including an empty list) never grants permission to retransmit.
   if(!Array.isArray(p.parts)||p.parts.length!==1||p.nextPartNumber!==null&&(!Number.isInteger(p.nextPartNumber)||Number(p.nextPartNumber)<=i.partNumber||Number(p.nextPartNumber)>t.partCount))return fail();
   return verifyProviderPart(p.parts[0],r.providerId,i);
  }),
  finish:(input:MultipartTarget,reference:MultipartProviderRef,intents:readonly PartIntent[],signal:AbortSignal)=>protect(async():Promise<ObjectGeneration>=>{
   const t=target(input,signal,true),r=ref(t,reference);
   if(!Array.isArray(intents)||intents.length!==t.partCount)return fail();
   const list=intents.map((x,n)=>{const i=part(t,x);if(i.partNumber!==n+1)return fail();return i;});
   const a=await authorize(signal);
   await requireUnfinished(t,a,r,signal);
   // Read bounded pages, enforce complete sequential coverage, reject extras.
   let n=1;
   while(n<=t.partCount){
    live(t,signal);
    const p=await post(a,'b2_list_parts',{fileId:r.providerId,startPartNumber:n,maxPartCount:100},signal);
    if(!Array.isArray(p.parts)||p.parts.length<1||p.parts.length>100||n+p.parts.length-1>t.partCount)return fail();
    for(const row of p.parts){verifyProviderPart(row,r.providerId,list[n-1]);n++;}
    if(p.nextPartNumber!==(n<=t.partCount?n:null))return fail();
   }
   live(t,signal);
   const p=await post(a,'b2_finish_large_file',{fileId:r.providerId,partSha1Array:list.map(i=>i.sha1)},signal);
   fileEvidence(t,a,p,'upload',r.providerId);
   return {objectId:t.objectId,generation:r.providerId};
  }),
  reconcileFinished:(input:MultipartTarget,reference:MultipartProviderRef,signal:AbortSignal)=>protect(async():Promise<ObjectGeneration>=>{
   const t=target(input,signal,false),r=ref(t,reference),a=await authorize(signal);
   if(await unfinished(t,a,signal))return fail();
   const v=await versions(t,a,signal);
   if(v.length!==1||v[0].action!=='upload'||v[0].providerId!==r.providerId)return fail();
   fileEvidence(t,a,await post(a,'b2_get_file_info',{fileId:r.providerId},signal),'upload',r.providerId);
   return {objectId:t.objectId,generation:r.providerId};
  })
 };
}

export function createB2MultipartStore(config:B2Config,http:typeof fetch=fetch){
 return createMultipartAdapter(config,http,false);
}
export function createB2MultipartInspectionStore(config:B2Config,http:typeof fetch){
 const a=createMultipartAdapter(config,http,true);
 return Object.freeze({destinationId:a.destinationId,reconcileStart:a.reconcileStart,reconcilePart:a.reconcilePart,reconcileFinished:a.reconcileFinished});
}
