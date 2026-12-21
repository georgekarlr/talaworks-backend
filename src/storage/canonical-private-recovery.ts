// Unregistered private v2 recovery service; no public or scheduled route.
// Cleanup credentials never enter transfer runtime. No unknown write retry.
import {createHash} from 'node:crypto';
import {createMachineTransport} from './attachment-http-identity.ts';
import {createHostedMachineTokenProvider,type HostedMachineConfig} from './hosted-machine-token-provider.ts';
import {parseScopedByosKeyConfig,destinationFingerprint,byosTransferAdapterConfig,type DestinationMode,type ByosTransferConfig} from './destination-manifest.ts';
import {createB2Access,boundedJson} from './b2-private-store.ts';
import {createB2MultipartInspectionStore} from './b2-multipart-cleanup-store.ts';
import {planMultipart,parsePartIntent,partGeometry} from './multipart-contract.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import type {createPrivateOperatorVerifier} from '../workers/private-operator-authorization.ts';
import type {VerifiedActor} from './transfer-repository.ts';
const fail=():never=>{throw Error('CANONICAL_RECOVERY_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const num=(x:unknown,min:number,max=Number.MAX_SAFE_INTEGER):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const digest=(x:unknown)=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
type AssertionVerifier=Awaited<ReturnType<typeof createPrivateOperatorVerifier>>;
type Config=Readonly<{
 machine:HostedMachineConfig;destination:ByosTransferConfig;mode:DestinationMode;
 transferInventory:Readonly<{subject:string;keyIds:readonly string[]}>;
 verifyOperator:AssertionVerifier;liveOperator:(actor:Readonly<VerifiedActor>,jobId:string)=>Promise<true>;
 machineHttp:typeof fetch;providerHttp:typeof fetch;
}>;
const rpcNames={open:'tw_attachment_http_v2_recovery_open',observe:'tw_attachment_http_v2_recovery_observe'} as const;
export function createCanonicalPrivateRecovery(config:Config){
 const machine=Object.freeze({...config.machine}),dest=Object.freeze(parseScopedByosKeyConfig(config.destination)),inventory=config.transferInventory;
 const mode=config.mode;
 if(machine.purpose!=='cleanup'||!['byos','talaworks_managed'].includes(mode)||!id(inventory?.subject)||inventory.subject===machine.subject||
 !Array.isArray(inventory.keyIds)||inventory.keyIds.length<1||inventory.keyIds.length>64||inventory.keyIds.some(k=>!opaque(k))||inventory.keyIds.includes(dest.keyId)||
 typeof config.verifyOperator!=='function'||typeof config.liveOperator!=='function'||
 typeof config.machineHttp!=='function'||typeof config.providerHttp!=='function')return fail();
 const {verifyOperator,liveOperator,machineHttp,providerHttp}=config;
 const fingerprint=destinationFingerprint(mode,dest),manifest=Object.freeze([Object.freeze({destinationId:dest.destinationId,mode,fingerprint})]),cfg=byosTransferAdapterConfig(dest);
 // Read/list-only inspection. No delete, cancel, upload, absence release
 // or independent termination assertion is available in this runtime.
 function scoped(signal:AbortSignal){
  let open=true;
  const http:typeof fetch=async(input,init)=>{
   if(!open||signal.aborted||init?.signal?.aborted||typeof input!=='string'||init?.redirect!=='manual'||init.cache!=='no-store')return fail();
   const u=new URL(input),method=init.method??'GET';
   if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash||u.search)return fail();
   if(u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&method==='GET'&&!init.body)return providerHttp(input,init);
   if(!/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)||method!=='POST'||typeof init.body!=='string'||init.body.length>4096)return fail();
   const action=u.pathname.slice('/b2api/v4/'.length);
   if(u.pathname!=='/b2api/v4/'+action)return fail();
   if(['b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files','b2_list_parts'].includes(action))return providerHttp(input,init);
   return fail();
  };
  return {http,close(){open=false;}};
 }
 async function singleObservation(w:{objectId:string;bytes:number},signal:AbortSignal,http:typeof fetch){
  const a=createB2Access(cfg,http,false,false,false,true),auth=await a.authorize(signal),name=a.objectName(w.objectId);
  const post=async(action:string,body:unknown)=>boundedJson(await a.request(auth.api+'/b2api/v4/'+action,{method:'POST',headers:{Authorization:auth.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},signal));
  const v=await post('b2_list_file_versions',{bucketId:cfg.bucketId,prefix:name,maxFileCount:10});
  const u=await post('b2_list_unfinished_large_files',{bucketId:cfg.bucketId,namePrefix:name,maxFileCount:10});
  if(!Array.isArray(v?.files)||v.files.length!==1||v.nextFileName!==null||v.nextFileId!==null||
   !Array.isArray(u?.files)||u.files.length!==0||u.nextFileId!==null)return fail();
  const f=v.files[0];
  if(f.accountId!==auth.accountId||f.bucketId!==cfg.bucketId||f.fileName!==name||f.action!=='upload'||
   f.contentLength!==w.bytes||!opaque(f.fileId)||! /^[a-f0-9]{40}$/.test(f.contentSha1??'')||signal.aborted)return fail();
  // Only a candidate generation observation: no SHA-256 readback, no
  // proof of complete termination, no publication or quota release.
  return {providerId:f.fileId as string,sha1:f.contentSha1 as string};
 }
 let active=false;
 return Object.freeze({async invoke(jobId:string,token:string,signal:AbortSignal){
  if(active||!id(jobId)||signal.aborted)return fail();active=true;
  try{
   const a=await verifyOperator(token);
   if(a.jobId!==jobId||!id(a.assertionId)||!id(a.actor.principalId)||!id(a.actor.sessionId))return fail();
   async function fresh(){
    if(signal.aborted||Date.now()>=a.expiresAt||await liveOperator(a.actor,jobId)!==true||signal.aborted||Date.now()>=a.expiresAt)return fail();
   }
   const t=createMachineTransport(machine,machineHttp),machineToken=createHostedMachineTokenProvider(machine,machineHttp);
   const common={p_job:jobId,p_operator:a.actor.principalId,p_session:a.actor.sessionId,p_assertion:a.assertionId,p_manifest:manifest};
   async function rpc(op:keyof typeof rpcNames,args:Record<string,unknown>={}){
    await fresh();const bearer=await machineToken();await t.verifyToken(bearer);await fresh();
    const body=JSON.stringify({...common,...args});
    if(new TextEncoder().encode(body).byteLength>16384)return fail();
    return t.request('/rest/v1/rpc/'+rpcNames[op],{method:'POST',headers:{apikey:t.publishableKey,authorization:'Bearer '+bearer,'content-type':'application/json'},body},65536);
   }
   const raw=await rpc('open');
   if(!exact(raw,'action,attemptId,bytes,cleanupKey,destinationId,expiresAt,fingerprint,generation,jobExpiresAt,jobId,kind,mode,objectId,operation,partBytes,partCount,providerId,reservationId,sha256'))return fail();
   const w=raw as Record<string,unknown>;
   if(w.jobId!==jobId||!id(w.attemptId)||!id(w.reservationId)||!id(w.objectId)||w.destinationId!==dest.destinationId||
    w.fingerprint!==fingerprint||w.mode!==mode||!num(w.bytes,1,MAX_STAGED_BYTES)||!hash(w.sha256)||!num(w.expiresAt,1)||
    !num(w.jobExpiresAt,1)||Date.now()>=w.jobExpiresAt||!['single','multipart'].includes(String(w.kind))||
    !(w.providerId===null||opaque(w.providerId))||!(w.generation===null||opaque(w.generation)))return fail();
   const g=w.kind==='multipart'?planMultipart(w.bytes):null;
   if(g?(w.partBytes!==g.partBytes||w.partCount!==g.partCount):(w.partBytes!==null||w.partCount!==null||w.providerId!==null))return fail();
   if(w.action==='inspect'){
    const op=w.operation as Record<string,unknown>;
    if(w.cleanupKey!==null||w.generation!==null||!exact(op,'action,intentDigest,operationId,partLength,partNumber,partSha1,partSha256')||
     !id(op.operationId)||!hash(op.intentDigest))return fail();
    const transport=scoped(signal);let provider:string,fact:unknown;
    try{
     if(w.kind==='single'){
      if(op.action!=='put'||op.partNumber!==null||op.partLength!==null||op.partSha1!==null||op.partSha256!==null)return fail();
      const seen=await singleObservation({objectId:w.objectId,bytes:w.bytes},signal,transport.http);
      provider=seen.providerId;fact=['single-generation-candidate',seen.sha1,w.bytes];
     }else{
      if(!g)return fail();
      const target={...g,sessionId:w.attemptId,objectId:w.objectId,destinationId:dest.destinationId,sha256:w.sha256,expiresAt:w.expiresAt};
      const store=createB2MultipartInspectionStore(cfg,transport.http);
      if(op.action==='part'){
       if(!opaque(w.providerId)||!num(op.partNumber,1,g.partCount))return fail();
       const p=parsePartIntent({...partGeometry(g,op.partNumber),bytes:op.partLength,sha1:op.partSha1,sha256:op.partSha256},g);
       const seen=await store.recoverPart(target,w.providerId,p,signal);
       if(seen.partNumber!==p.partNumber||seen.bytes!==p.bytes||seen.sha1!==p.sha1||seen.sha256!==p.sha256)return fail();
       provider=w.providerId;fact=['part',p];
      }else{
       if(!['start','finish'].includes(String(op.action))||op.partNumber!==null||op.partLength!==null||op.partSha1!==null||op.partSha256!==null||
        (op.action==='start'?w.providerId!==null:!opaque(w.providerId)))return fail();
       const seen=await store.inspect(target,w.providerId as string|null,signal);
       if(seen.state!==(op.action==='start'?'unfinished':'finished')||!opaque(seen.providerId))return fail();
       provider=seen.providerId;fact=[op.action,seen.state];
      }
     }
    }finally{transport.close();}
    const evidence=digest(['tw-v2-positive-recovery-v1',jobId,w.attemptId,w.objectId,op.operationId,op.intentDigest,provider,fact]);
    if(await rpc('observe',{p_operation:op.operationId,p_intent:op.intentDigest,p_provider:provider,p_digest:evidence})!==true)return fail();
    return Object.freeze({status:'observed-held' as const});
   }
   return fail(); // all destructive jobs denied, even with an apparent proof
  }catch{return fail();}finally{active=false;}
 }});
}
