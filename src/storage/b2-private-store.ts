import {validCapabilities} from './managed-application-key.ts';
import {createHash} from 'node:crypto';
import {MAX_STAGED_BYTES,type StagedReservation} from './staged-object-verifier.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {StorageUnavailable,type ObjectGeneration,type PrivateObjectStore} from './private-object-store.ts';
import type {VerifiedRemovalStore,CleanupTarget} from './attachment-cleanup.ts';
export type B2Config={destinationId:string;bucketId:string;keyId:string;applicationKey:string;prefix:string;expectedAccountId?:string;managedTransfer?:boolean};
type Fetch=typeof fetch;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
const fail=():never=>{throw new StorageUnavailable();};
const token=(x:unknown):x is string=>typeof x==='string'&&/^[!-~]{1,4096}$/.test(x);
const opaqueString=(x:unknown):x is string=>typeof x==='string'&&opaque.test(x);
function origin(value:unknown,kind:'api'|'download'){
 if(typeof value!=='string')return fail();
 const u=new URL(value);
 const host=kind==='api'?/^api[0-9]+\.backblazeb2\.com$/:/^f[0-9]+\.backblazeb2\.com$/;
 if(u.protocol!=='https:'||u.port||u.username||u.password||u.search||u.hash||u.pathname!=='/'||!host.test(u.hostname))return fail();
 return u.origin;
}
function uploadUrl(value:unknown,bucket:string){
 if(typeof value!=='string')return fail();
 const u=new URL(value);
 const path=u.pathname.split('/');
 if(u.protocol!=='https:'||u.port||u.username||u.password||u.hash||!/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)||
 path[1]!=='b2api'||path[2]!=='v4'||path[3]!=='b2_upload_file')return fail();
 const pathForm=path.length===6&&path[4]===bucket&&opaque.test(path[5])&&!u.search;
 const queryForm=path.length===4&&u.searchParams.get('bucket')===bucket&&opaque.test(u.searchParams.get('cvt')??'')&&[...u.searchParams.keys()].sort().join(',')==='bucket,cvt';
 if(!pathForm&&!queryForm)return fail();
 return u.toString();
}
export async function boundedJson(r:Response){
 if(!r.ok||!r.body){await r.body?.cancel().catch(()=>{});return fail();}
 const reader=r.body.getReader(),parts:Uint8Array[]=[];let size=0;
 try{
  while(true){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>65536)return fail();parts.push(value);}
  return JSON.parse(Buffer.concat(parts).toString('utf8'));
 }finally{await reader.cancel().catch(()=>{});reader.releaseLock();}
}
// Internal server-only access shared by the multipart candidate; never pass to a browser.
type AccessRole='inventory'|'transfer'|'multipart-transfer'|'inspection'|'cleanup'|'multipart-cleanup';
function createScopedB2Access(config:B2Config,http:Fetch,role:AccessRole,owner=false,document=false){
 const {destinationId,bucketId,keyId,applicationKey,prefix,expectedAccountId}=config;
 const required=role==='inventory'?['listFiles','listBuckets']:role==='inspection'?['readFiles','listFiles','listBuckets']:role==='multipart-cleanup'?['listFiles','deleteFiles','listBuckets','writeFiles']:role==='cleanup'?['listFiles','deleteFiles','listBuckets']:['readFiles','writeFiles','listBuckets',...(role==='multipart-transfer'?['listFiles']:[])];
 // Only the managed transfer path can use a bucket-scoped standard key.
 // Allowed calls still come from the transfer transport, never the provider permission list.
 if(owner&&(!expectedAccountId||prefix!=='own-'+destinationId+'/'||!['transfer','cleanup'].includes(role)))return fail();
 const managed=owner||document&&role==='cleanup'&&!!expectedAccountId&&/^org-[a-f0-9-]{36}\/$/.test(prefix)||config.managedTransfer===true&&!!expectedAccountId&&(role==='transfer'||role==='multipart-transfer')&&
  /^org-[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}\/$/.test(prefix);
 const permitted=[...required,'listAllBucketNames',...(role==='transfer'?['listFiles']:[])];
 if((expectedAccountId!==undefined&&!opaque.test(expectedAccountId))||!uuid.test(destinationId)||!opaque.test(bucketId)||!opaque.test(keyId)||!token(applicationKey)||!/^[a-z0-9-]{1,40}\/$/.test(prefix))fail();
 const objectName=(id:string)=>{if(!uuid.test(id))return fail();return prefix+destinationId+'/'+id;};
 async function request(url:string,init:RequestInit,signal:AbortSignal){
  if(signal.aborted)return fail();
  // workerd's reviewed compatibility date supports manual redirects. Reject
  // every redirect response before parsing or using any provider credentials.
  const response=await http(url,{...init,redirect:'manual',cache:'no-store',signal:AbortSignal.any([signal,AbortSignal.timeout(15000)])});
  if(response.status>=300&&response.status<400){await response.body?.cancel().catch(()=>{});return fail();}
  return response;
 }
 async function authorize(signal:AbortSignal){
  const data=await boundedJson(await request('https://api.backblazeb2.com/b2api/v4/b2_authorize_account',{headers:{Authorization:'Basic '+Buffer.from(keyId+':'+applicationKey).toString('base64')}},signal));
  const a=data?.apiInfo?.storageApi,allowed=a?.allowed;
  if(!token(data?.authorizationToken)||!opaqueString(data?.accountId)||(expectedAccountId!==undefined&&data.accountId!==expectedAccountId)||!Array.isArray(allowed?.buckets)||allowed.buckets.length!==1||allowed.buckets[0]?.id!==bucketId||
   (allowed.namePrefix!==prefix+destinationId+'/'&&!(managed&&allowed.namePrefix===null))||
   !validCapabilities(allowed.capabilities)||
   !required.every(x=>allowed.capabilities.includes(x))||(!managed&&allowed.capabilities.some((x:string)=>!permitted.includes(x))))return fail();
  const api=origin(a.apiUrl,'api'),download=origin(a.downloadUrl,'download'),auth=data.authorizationToken;
  // Read actual bucket privacy, do not infer it from app-key scope.
  const buckets=await boundedJson(await request(api+'/b2api/v4/b2_list_buckets',{method:'POST',headers:{Authorization:auth,'Content-Type':'application/json'},body:JSON.stringify({accountId:data.accountId,bucketId})},signal));
  if(!Array.isArray(buckets?.buckets)||buckets.buckets.length!==1||buckets.buckets[0]?.bucketId!==bucketId||buckets.buckets[0]?.bucketType!=='allPrivate'||
   (managed&&allowed.namePrefix===null&&(buckets.buckets[0].bucketName!=='talaworks-production'||buckets.buckets[0].accountId!==expectedAccountId)))return fail();
  return {api,download,auth,accountId:data.accountId as string};
 }
 return {destinationId,bucketId,objectName,request,authorize};
}
// Existing callers retain their exact capability inventory.
export function createB2Access(config:B2Config,http:Fetch,cleanup:boolean,requireList=false,multipartCleanup=false,inspection=false){
 if(multipartCleanup&&!cleanup||inspection&&(cleanup||requireList||multipartCleanup))return fail();
 if(inspection)return createScopedB2Access(config,http,'inventory');
 return createScopedB2Access(config,http,multipartCleanup?'multipart-cleanup':cleanup?'cleanup':requireList?'multipart-transfer':'transfer');
}
// Strict inspection credentials: no writeFiles, deleteFiles, key management,
// retention or bypass capabilities accepted, even if the transport is read-only.
export function createB2InspectionAccess(config:B2Config,http:Fetch){
 return createScopedB2Access(config,http,'inspection');
}
// Read-only startup check: never writes, lists object contents or grants access.
export async function verifyManagedDestination(config:B2Config,signal:AbortSignal,http:Fetch=fetch){
 try{await createB2Access(config,http,false).authorize(signal);if(signal.aborted)return fail();}catch{return fail();}
}
export async function verifyRemovalDestination(config:B2Config,signal:AbortSignal,http:Fetch=fetch){
 try{await createB2Access(config,http,true).authorize(signal);if(signal.aborted)return fail();}catch{return fail();}
}
type B2Access=ReturnType<typeof createScopedB2Access>;
function createGenerationReader({objectName,request,authorize}:Pick<B2Access,'objectName'|'request'|'authorize'>):PrivateObjectStore['reader']{
 return function reader(reference:ObjectGeneration){
   const ref={...reference};
   return {async *read(id,limit,signal){
    let reader:ReadableStreamDefaultReader<Uint8Array>|undefined;
    try{
     if(id!==ref.objectId||!opaque.test(ref.generation)||!Number.isInteger(limit)||limit<1||limit>MAX_STAGED_BYTES)return fail();
     const name=objectName(id),a=await authorize(signal);
     const url=new URL(a.download+'/b2api/v4/b2_download_file_by_id');url.searchParams.set('fileId',ref.generation);
     const r=await request(url.toString(),{headers:{Authorization:a.auth,'Accept-Encoding':'identity'}},signal);
     if(r.status!==200||!r.body||r.headers.get('X-Bz-File-Id')!==ref.generation||decodeURIComponent(r.headers.get('X-Bz-File-Name')??'')!==name||r.headers.get('Content-Length')!==String(limit)||r.headers.has('Content-Encoding')){await r.body?.cancel();return fail();}
     reader=r.body.getReader();let read=0;
     while(true){const {done,value}=await reader.read();if(done)break;if(signal.aborted||value.length>limit-read)return fail();read+=value.length;yield value;}
     if(read!==limit)return fail();
    }catch{return fail();}
    finally{if(reader){await reader.cancel().catch(()=>{});reader.releaseLock();}}
   }};
  }
}
// Reader-only surface; no put method and no default network transport.
export function createB2InspectionReader(config:B2Config,http:Fetch){
 const access=createB2InspectionAccess(config,http);
 return Object.freeze({destinationId:access.destinationId,reader:createGenerationReader(access)});
}
export function createB2PrivateStore(config:B2Config,http:Fetch=fetch):PrivateObjectStore{
 return privateStore(createB2Access(config,http,false));
}
function privateStore({destinationId,bucketId,objectName,request,authorize}:B2Access):PrivateObjectStore{
 return {
  destinationId,
  async put(reservation,input,signal){
   try{
    if(input.byteLength<1||input.byteLength>MAX_STAGED_BYTES)return fail();
    const bytes=Buffer.from(input);
    const name=objectName(reservation.objectId);
    if(signal.aborted||Date.now()>=reservation.expiresAt||!Number.isInteger(reservation.expectedBytes)||reservation.expectedBytes<1||reservation.expectedBytes>MAX_STAGED_BYTES||
     bytes.byteLength!==reservation.expectedBytes||!isAttachmentMime(reservation.expectedMime)||!reservation.allowedMimeTypes.includes(reservation.expectedMime)||
     createHash('sha256').update(bytes).digest('hex')!==reservation.expectedSha256)return fail();
    const a=await authorize(signal);
    const u=await boundedJson(await request(a.api+'/b2api/v4/b2_get_upload_url',{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify({bucketId})},signal));
    if(u?.bucketId!==bucketId||!token(u?.authorizationToken)||Date.now()>=reservation.expiresAt)return fail();
    const sha1=createHash('sha1').update(bytes).digest('hex');
    const data=await boundedJson(await request(uploadUrl(u.uploadUrl,bucketId),{method:'POST',headers:{Authorization:u.authorizationToken,'X-Bz-File-Name':encodeURIComponent(name),'Content-Type':'application/octet-stream','Content-Length':String(bytes.byteLength),'X-Bz-Content-Sha1':sha1},body:bytes},signal));
    if(data?.bucketId!==bucketId||data?.fileName!==name||data?.contentLength!==bytes.byteLength||data?.contentSha1!==sha1||data?.action!=='upload'||typeof data?.fileId!=='string'||!opaque.test(data.fileId))return fail();
    return {objectId:reservation.objectId,generation:data.fileId};
   }catch{return fail();}
  },
  reader:createGenerationReader({objectName,request,authorize}),
 };
}

/** Known generation only. Unexpected versions or unfinished uploads require operator reconciliation.
 * Separate key has list/delete capability, never write or retention bypass. */
export function createB2RemovalStore(config:B2Config,http:Fetch=fetch):VerifiedRemovalStore{
 return removalStore(createB2Access(config,http,true));
}
function removalStore({destinationId,bucketId,objectName,request,authorize}:B2Access):VerifiedRemovalStore{
 return {destinationId,async removeAndVerifyAbsent(target:CleanupTarget,signal:AbortSignal){
  try{
   if(target.destinationId!==destinationId||!opaque.test(target.generation)||signal.aborted)return 'unknown';
   const name=objectName(target.objectId);
   const a=await authorize(signal);
   const post=async(method:string,body:Record<string,unknown>)=>boundedJson(await request(a.api+'/b2api/v4/'+method,{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},signal));
   async function list(){
    const data=await post('b2_list_file_versions',{bucketId,prefix:name,maxFileCount:10});
    // Prefix is deliberately exact opaque key. Any pagination, unexpected suffix,
    // start/hide marker or extra generation fails closed, never bulk deletes.
    if(!Array.isArray(data?.files)||data.nextFileName!==null||data.nextFileId!==null||data.files.length>1)return fail();
    if(data.files.some((f:Record<string,unknown>)=>f.bucketId!==bucketId||f.fileName!==name||f.fileId!==target.generation||f.action!=='upload'))return fail();
    const unfinished=await post('b2_list_unfinished_large_files',{bucketId,namePrefix:name,maxFileCount:10});
    if(!Array.isArray(unfinished?.files)||unfinished.files.length!==0||unfinished.nextFileId!==null)return fail();
    return data.files.length;
   }
   if(await list()===1){
    const result=await post('b2_delete_file_version',{fileName:name,fileId:target.generation});
    if(result?.fileId!==target.generation||result?.fileName!==name)return 'unknown';
   }
   if(signal.aborted||await list()!==0||signal.aborted)return 'unknown';
   return 'verified_absent';
  }catch{return 'unknown';}
 }};
}

// Owner documents use a disjoint namespace. Case cleanup retains its dedicated key policy.
export function ownerStore(config:Omit<B2Config,'prefix'>,http:Fetch){
 const scoped={...config,prefix:'own-'+config.destinationId+'/'};
 const read=createScopedB2Access(scoped,http,'transfer',true);
 const cleanup=createScopedB2Access(scoped,http,'cleanup',true);
 return {...privateStore(read),...removalStore(cleanup),
  async recoverVersion(id:string,signal:AbortSignal):Promise<string|null>{
   const name=cleanup.objectName(id),auth=await cleanup.authorize(signal);
   const data=await boundedJson(await cleanup.request(auth.api+'/b2api/v4/b2_list_file_versions',{
    method:'POST',headers:{Authorization:auth.auth,'Content-Type':'application/json'},
    body:JSON.stringify({bucketId:config.bucketId,prefix:name,maxFileCount:2})
   },signal));
   if(!Array.isArray(data?.files)||data.nextFileName!==null||data.nextFileId!==null||data.files.length>1)return fail();
   if(!data.files.length)return null; // owner documents only allow single-request uploads
   const f=data.files[0];
   if(f.fileName!==name||f.bucketId!==config.bucketId||f.action!=='upload'||!opaqueString(f.fileId))return fail();
   return f.fileId;
  }
 };
}

// Reserved for the signed managed document transition. No arbitrary object names.
export function documentRemovalStore(config:B2Config,http:Fetch){
 return removalStore(createScopedB2Access(config,http,'cleanup',false,true));
}
