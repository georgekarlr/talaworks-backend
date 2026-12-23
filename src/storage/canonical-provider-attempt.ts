// Source-only provider attempt boundary for the 13D9B/C canonical SQL
// candidate. No serving registration, provider fallback or automatic retry.
// One instance per operation; only the canonical durable spend can authorize
// the first mutation. The trusted repository must commit before returning true.
import {createHmac,createHash,randomUUID} from 'node:crypto';
import {createB2PrivateStore} from './b2-private-store.ts';
import {createB2MultipartStore,type MultipartTarget} from './b2-multipart-store.ts';
import {parseScopedByosKeyConfig,destinationFingerprint,managedTransferConfig,byosTransferAdapterConfig,type ByosTransferConfig,type DestinationMode} from './destination-manifest.ts';
import {parsePartIntent,planMultipart,type PartIntent} from './multipart-contract.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {MAX_STAGED_BYTES,verifyStagedObject} from './staged-object-verifier.ts';
import type {TransferClaim} from './attachment-transfer.ts';
import type {ObjectGeneration} from './private-object-store.ts';
import type {VerifiedActor} from './transfer-repository.ts';
const fail=():never=>{throw Error('CANONICAL_PROVIDER_ATTEMPT_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const int=(x:unknown,min:number,max=Number.MAX_SAFE_INTEGER):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const digest=(algorithm:string,b:Uint8Array)=>createHash(algorithm).update(b).digest('hex');
export type CanonicalProviderScope=Readonly<{
 claim:TransferClaim;actor:VerifiedActor;submissionId:string;draftId:string|null;caseRevision:number;slotId:string;
 mode:DestinationMode;fingerprint:string;transferKind:'single'|'multipart';partBytes:number|null;partCount:number|null;
}>;
export type CanonicalDispatchIntent=Readonly<{
 attemptId:string;operationId:string;sequence:number;action:'put'|'start'|'part'|'finish';intentDigest:string;
 partNumber:number|null;partLength:number|null;partSha1:string|null;partSha256:string|null;
 providerId:string|null;finishParts:readonly PartIntent[]|null;
}>;
export type CanonicalDispatchObservation=Readonly<{operation:CanonicalDispatchIntent;providerId:string;resultDigest:string}>;
export type CanonicalDispatchPort=Readonly<{
 // The caller must revalidate live actor/session, exact scope and capacity
 // in the same SQL transaction that spends the one-use operation. False,
 // failure, timeout or lost acknowledgment never grants permission.
 spend:(scope:CanonicalProviderScope,intent:CanonicalDispatchIntent)=>Promise<true|false>;
 // Privately validate provider provenance and record exact positive facts.
 // A lost observation acknowledgment never authorizes another mutation.
 observe:(scope:CanonicalProviderScope,observation:CanonicalDispatchObservation)=>Promise<true|false>;
 unknown:(scope:CanonicalProviderScope,intent:CanonicalDispatchIntent)=>Promise<void>;
}>;
type Input=Readonly<{scope:CanonicalProviderScope;destination:ByosTransferConfig;intentKey:Uint8Array;port:CanonicalDispatchPort;http:typeof fetch;clock?:()=>number;stored?:ObjectGeneration}>;
function pin(s:CanonicalProviderScope):CanonicalProviderScope{
 if(!exact(s,'actor,caseRevision,claim,draftId,fingerprint,mode,partBytes,partCount,slotId,submissionId,transferKind')||
 !exact(s.actor,'principalId,sessionId')||!uuid(s.actor.principalId)||!uuid(s.actor.sessionId)||!uuid(s.submissionId)||!uuid(s.slotId)||
 !(s.draftId===null||uuid(s.draftId))||!int(s.caseRevision,1,2147483646)||!hash(s.fingerprint)||
 !['byos','talaworks_managed'].includes(s.mode)||!['single','multipart'].includes(s.transferKind))return fail();
 const c=s.claim;
 if(!exact(c,'allowedMimeTypes,attemptId,destinationId,draftRevision,expectedBytes,expectedMime,expectedSha256,expiresAt,objectId,reservationId')||
 !uuid(c.attemptId)||!uuid(c.destinationId)||!uuid(c.objectId)||!uuid(c.reservationId)||!int(c.draftRevision,1,2147483646)||
 !int(c.expectedBytes,1,MAX_STAGED_BYTES)||!int(c.expiresAt,1)||!hash(c.expectedSha256)||!isAttachmentMime(c.expectedMime)||
 !Array.isArray(c.allowedMimeTypes)||c.allowedMimeTypes.length!==1||c.allowedMimeTypes[0]!==c.expectedMime||
 s.draftId===null&&s.caseRevision!==c.draftRevision)return fail();
 if(s.transferKind==='single'){
  if(s.partBytes!==null||s.partCount!==null)return fail();
 }else{
  const g=planMultipart(c.expectedBytes);
  if(s.partBytes!==g.partBytes||s.partCount!==g.partCount)return fail();
 }
 return Object.freeze({...s,actor:Object.freeze({...s.actor}),claim:Object.freeze({...c,allowedMimeTypes:Object.freeze([c.expectedMime])})});
}
type Mutation=Readonly<{action:CanonicalDispatchIntent['action'];providerId:string|null;part:PartIntent|null;body:Uint8Array|null;parts:readonly PartIntent[]|null}>;
export function createCanonicalProviderAttempt(input:Input){
 const scope=pin(input.scope),c=scope.claim,d=Object.freeze(parseScopedByosKeyConfig(input.destination)),port=input.port;
 if(d.destinationId!==c.destinationId||destinationFingerprint(scope.mode,d)!==scope.fingerprint||
 !(input.intentKey instanceof Uint8Array)||input.intentKey.byteLength!==32||typeof input.http!=='function'||
 typeof port?.spend!=='function'||typeof port.observe!=='function'||typeof port.unknown!=='function')return fail();
 const key=new Uint8Array(input.intentKey),clock=input.clock??Date.now,http=input.http;
 const spend=port.spend.bind(port),observe=port.observe.bind(port),unknown=port.unknown.bind(port);
 const cfg=scope.mode==='talaworks_managed'?managedTransferConfig(d):byosTransferAdapterConfig(d),name=d.prefix+d.destinationId+'/'+c.objectId;
 const mac=(value:unknown)=>createHmac('sha256',key).update(JSON.stringify(value)).digest('hex');
 const scopeDigest=mac(['tw-canonical-attempt-scope-v2',scope.actor.principalId,scope.actor.sessionId,scope.submissionId,scope.draftId,
  scope.caseRevision,scope.slotId,c.reservationId,c.attemptId,c.objectId,c.destinationId,scope.mode,scope.fingerprint,c.draftRevision,
  c.expectedBytes,c.expectedSha256,c.expectedMime,c.expiresAt,scope.transferKind,scope.partBytes,scope.partCount]);
 let spentLocally=false,verifiedRef:ObjectGeneration|undefined,reading=false;
 // Read-only continuation: supplied exclusively from a freshly authorized
 // canonical stored-work projection, never from browser or provider input.
 if(input.stored!==undefined){
  if(scope.transferKind!=='multipart'||!exact(input.stored,'generation,objectId')||input.stored.objectId!==c.objectId||!opaque(input.stored.generation))return fail();
  verifiedRef=Object.freeze({...input.stored});spentLocally=true;
 }
 function fresh(signal:AbortSignal){if(!signal||signal.aborted||!int(clock(),0)||clock()>=c.expiresAt)return fail();}
 function bytes(source:Uint8Array,length:number,sha256:string,sha1?:string){
  if(!(source instanceof Uint8Array)||source.byteLength!==length||length>MAX_STAGED_BYTES)return fail();
  const copy=Buffer.from(source);
  if(digest('sha256',copy)!==sha256||sha1!==undefined&&digest('sha1',copy)!==sha1)return fail();
  return copy;
 }
 function multipartTarget():MultipartTarget{
  if(scope.transferKind!=='multipart'||scope.partBytes===null||scope.partCount===null)return fail();
  // A distinct canonical v2 attempt ID is the provider metadata session ID.
  // It is NOT the legacy multipart ledger session identity.
  return Object.freeze({sessionId:c.attemptId,objectId:c.objectId,destinationId:c.destinationId,sha256:c.expectedSha256,
   expiresAt:c.expiresAt,bytes:c.expectedBytes,partBytes:scope.partBytes,partCount:scope.partCount});
 }
 function providerRef(id:string){if(!opaque(id))return fail();return Object.freeze({objectId:c.objectId,providerId:id});}
 function json(body:unknown){
  if(typeof body!=='string'||body.length>65536)return fail();
  const v=JSON.parse(body);if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v;
 }
 function mutationName(u:URL){
  const path=u.pathname.split('/');return path[1]==='b2api'&&path[2]==='v4'?path[3]:undefined;
 }
 // The existing adapters authenticate exact bucket/prefix, provider-issued
 // URL and token. This additional boundary refuses every other mutation and
 // validates the actual body/target immediately before forwarding.
 function scopedHttp(m:Mutation|null,signal:AbortSignal){
  let open=true,forwarded=false;
  const fetcher:typeof fetch=async(input,init)=>{
   if(!open||signal.aborted||init?.signal?.aborted||typeof input!=='string'||init?.redirect!=='manual'||init.cache!=='no-store')return fail();
   const u=new URL(input),method=init.method??'GET',action=mutationName(u);
   if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash)return fail();
   const api=/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname),pod=/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname);
   if(method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search&&!init.body)return http(input,init);
   if(method==='POST'&&api&&u.pathname==='/b2api/v4/'+action&&!u.search&&
    ['b2_list_buckets','b2_get_upload_url','b2_list_unfinished_large_files','b2_list_file_versions','b2_list_parts','b2_get_upload_part_url'].includes(action??'')){
    // Existing adapter constructs exact private read/preparation calls.
    // No data mutation is authorized by these requests.
    if(!m&&action!=='b2_list_buckets')return fail();
    return http(input,init);
   }
   if(!m&&method==='GET'&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
    [...u.searchParams.keys()].join(',')==='fileId'&&u.searchParams.get('fileId')===verifiedRef?.generation&&!init.body)return http(input,init);
   if(!m||forwarded||method!=='POST')return fail();
   const expected={put:'b2_upload_file',start:'b2_start_large_file',part:'b2_upload_part',finish:'b2_finish_large_file'}[m.action];
   if(action!==expected)return fail();
   fresh(signal);
   if(m.action==='put'||m.action==='part'){
    if(!pod||!(init.body instanceof Uint8Array)||!m.body||init.body.byteLength!==m.body.byteLength||
     digest('sha256',init.body)!==digest('sha256',m.body))return fail();
    const h=new Headers(init.headers);
    if(h.get('content-length')!==String(m.body.byteLength)||h.get('content-type')!=='application/octet-stream'||
     h.get('x-bz-content-sha1')!==digest('sha1',m.body))return fail();
    if(m.action==='put'){
     if(h.get('x-bz-file-name')!==encodeURIComponent(name))return fail();
    }else if(!m.part||h.get('x-bz-part-number')!==String(m.part.partNumber)||u.pathname.split('/')[4]!==m.providerId)return fail();
   }else{
    if(!api||u.pathname!=='/b2api/v4/'+action||u.search)return fail();
    const v=json(init.body);
    if(m.action==='start'){
     if(!exact(v,'bucketId,contentType,fileInfo,fileName')||v.bucketId!==d.bucketId||v.fileName!==name||
      v.contentType!=='application/octet-stream'||!exact(v.fileInfo,'tw_session_id,tw_sha256')||
      v.fileInfo.tw_session_id!==c.attemptId||v.fileInfo.tw_sha256!==c.expectedSha256)return fail();
    }else if(!exact(v,'fileId,partSha1Array')||v.fileId!==m.providerId||!m.parts||
     JSON.stringify(v.partSha1Array)!==JSON.stringify(m.parts.map(p=>p.sha1)))return fail();
   }
   forwarded=true;return http(input,init);
  };
  return Object.freeze({fetcher,close(){open=false;},forwarded:()=>forwarded});
 }
 async function mutate<T>(m:Mutation,sequence:number,signal:AbortSignal,work:(fetcher:typeof fetch)=>Promise<T>,
  project:(value:T)=>{providerId:string;fact:unknown;ref?:ObjectGeneration}):Promise<T>{
  if(spentLocally)return fail();spentLocally=true;fresh(signal);
  const operationId=randomUUID();
  const operation=Object.freeze({attemptId:c.attemptId,operationId,sequence,action:m.action,
   intentDigest:mac(['tw-canonical-provider-operation-v2',scopeDigest,operationId,sequence,m.action,m.providerId,m.part,
    m.body?digest('sha256',m.body):null,m.parts]),
   partNumber:m.part?.partNumber??null,partLength:m.part?.bytes??null,partSha1:m.part?.sha1??null,partSha256:m.part?.sha256??null,providerId:m.providerId,finishParts:m.parts});
  // Never dispatch on a false, failed or lost spend acknowledgment.
  if(await spend(scope,operation)!==true)return fail();
  const transport=scopedHttp(m,signal);
  try{
   fresh(signal);
   const value=await work(transport.fetcher),p=project(value);
   if(!transport.forwarded()||!opaque(p.providerId))return fail();
   const observation=Object.freeze({operation,providerId:p.providerId,
    resultDigest:mac(['tw-canonical-provider-result-v2',scopeDigest,operation.operationId,operation.intentDigest,p.providerId,p.fact])});
   // Record positive evidence even if the request was canceled after the
   // provider response; never publish via this boundary.
   if(await observe(scope,observation)!==true)return fail();
   if(p.ref)verifiedRef=Object.freeze({...p.ref});
   return value;
  }catch{
   // One best-effort quarantine marker, not a retry of any provider write.
   // Even if marker fails, the durable spent intent remains unresolved.
   try{await unknown(scope,operation);}catch{/* retain original uncertainty */}
   return fail();
  }finally{transport.close();}
 }
 function generation(ref:ObjectGeneration){
  if(!exact(ref,'generation,objectId')||ref.objectId!==c.objectId||!opaque(ref.generation))return fail();
  return {providerId:ref.generation,fact:['generation',ref.objectId,ref.generation],ref};
 }
 return Object.freeze({
  put(source:Uint8Array,signal:AbortSignal){
   if(scope.transferKind!=='single')return fail();
   const body=bytes(source,c.expectedBytes,c.expectedSha256);
   return mutate({action:'put',providerId:null,part:null,body,parts:null},1,signal,
    http=>createB2PrivateStore(cfg,http).put(c,body,signal),generation);
  },
  start(signal:AbortSignal){
   const t=multipartTarget();
   return mutate({action:'start',providerId:null,part:null,body:null,parts:null},1,signal,
    http=>createB2MultipartStore(cfg,http).start(t,signal),ref=>{
     if(ref.objectId!==c.objectId||!opaque(ref.providerId))return fail();
     return {providerId:ref.providerId,fact:['started',ref.objectId,ref.providerId]};
    });
  },
  part(providerId:string,input:PartIntent,source:Uint8Array,signal:AbortSignal){
   const t=multipartTarget(),ref=providerRef(providerId),part=Object.freeze(parsePartIntent(input,t));
   const body=bytes(source,part.bytes,part.sha256,part.sha1);
   return mutate({action:'part',providerId,part,body,parts:null},part.partNumber+1,signal,
    http=>createB2MultipartStore(cfg,http).uploadPart(t,ref,part,body,signal),result=>{
     if(result.partNumber!==part.partNumber||result.bytes!==part.bytes||result.sha1!==part.sha1||result.sha256!==part.sha256)return fail();
     return {providerId,fact:['part',part]};
    });
  },
  finish(providerId:string,inputs:readonly PartIntent[],signal:AbortSignal){
   const t=multipartTarget(),ref=providerRef(providerId);
   if(!Array.isArray(inputs)||inputs.length!==t.partCount)return fail();
   const parts=Object.freeze(inputs.map((p,i)=>{const v=Object.freeze(parsePartIntent(p,t));if(v.partNumber!==i+1)return fail();return v;}));
   return mutate({action:'finish',providerId,part:null,body:null,parts},t.partCount+2,signal,
    http=>createB2MultipartStore(cfg,http).finish(t,ref,parts,signal),value=>{
     if(value.generation!==providerId)return fail();return generation(value);
    });
  },
  // Only the exact generation positively observed and durably recorded by
  // this invocation is available for readback. Future canonical commit
  // wrapper must revalidate scope, receipt and generation atomically.
  async verifyStored(signal:AbortSignal){
   if(!verifiedRef||reading)return fail();reading=true;fresh(signal);
   const ref=verifiedRef,transport=scopedHttp(null,signal);
   try{
    const evidence=await verifyStagedObject(c,createB2PrivateStore(cfg,transport.fetcher).reader(ref),clock,signal);
    return Object.freeze({ref,evidence:Object.freeze(evidence)});
   }finally{transport.close();reading=false;}
  }
 });
}
