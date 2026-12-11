// Unmounted request-owned multipart composition. Only trusted injected
// transport and provider HTTP; serving must additionally restrict their lanes.
import {createHash,createHmac,randomUUID} from 'node:crypto';
import type {VerifiedActor} from './transfer-repository.ts';
import type {createWorkflowProofSigner,WorkflowSignedCall,WorkflowSignedOperation} from './workflow-attachment-signed-contract.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig,destinationFingerprint,type ByosTransferConfig,type RuntimeDestination} from './destination-manifest.ts';
import {resolveWorkflowAttachmentDestination} from './workflow-attachment-destination-selector.ts';
import {parseWorkflowTransferRequest} from './workflow-attachment-contract.ts';
import {parseWorkflowMultipartWork,createWorkflowMultipartPublication} from './workflow-attachment-multipart-work.ts';
import {parseMultipartProgress,parsePartIntent,partGeometry,type PartIntent} from './multipart-contract.ts';
import {createB2MultipartStore,type MultipartTarget} from './b2-multipart-store.ts';
import {createB2PrivateStore} from './b2-private-store.ts';
import {createOwnedBodyBoundary,type OwnedBody} from './owned-binary-body.ts';
import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_MULTIPART_UNCONFIRMED');};
const opaque=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);
type Config=Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;signal:AbortSignal;request:unknown;
 managed:readonly ByosTransferConfig[];byos:readonly ByosTransferConfig[];intentKey:Uint8Array;
 sign:ReturnType<typeof createWorkflowProofSigner>;
 transport:(call:WorkflowSignedCall,signal:AbortSignal)=>Promise<unknown>;
 providerHttp:typeof fetch;
}>;
type Work=ReturnType<typeof parseWorkflowMultipartWork>;
function progress(w:Work){
 return Object.freeze({progress:w.progress,unresolvedSequence:w.unresolvedSequence,providerFinished:w.generation!==null,dispatchable:w.dispatchable});
}
export function createWorkflowMultipartRuntime(config:Config){
 const {signal,verify,sign,transport,providerHttp}=config;
 const actor=Object.freeze({...config.actor}),request=parseWorkflowTransferRequest(config.request);
 if(!storageId(actor.principalId)||!storageId(actor.sessionId)||signal.aborted||
 !(config.intentKey instanceof Uint8Array)||config.intentKey.length!==32||config.intentKey.every(x=>x===0)||
 !Array.isArray(config.managed)||!Array.isArray(config.byos)||config.managed.length+config.byos.length>1024)return fail();
 const key=new Uint8Array(config.intentKey),catalog:RuntimeDestination[]=[],index=new Map<string,ByosTransferConfig>();
 for(const mode of ['talaworks_managed','byos'] as const)for(const raw of mode==='byos'?config.byos:config.managed){
  const d=Object.freeze(parseScopedByosKeyConfig(raw));if(index.has(d.destinationId))return fail();
  index.set(d.destinationId,d);catalog.push(Object.freeze({destinationId:d.destinationId,mode,fingerprint:destinationFingerprint(mode,d)}));
 }
 const owned=createOwnedBodyBoundary(fail);let used=false;
 async function live(){const a=await verify();if(signal.aborted||a.principalId!==actor.principalId||a.sessionId!==actor.sessionId)return fail();}
 async function once<T>(fn:()=>Promise<T>){if(used||signal.aborted)return fail();used=true;try{return await fn();}finally{key.fill(0);}}
 const mac=(data:unknown)=>createHmac('sha256',key).update(JSON.stringify(data)).digest('hex');
 async function context(){
  const {destination:d}=await resolveWorkflowAttachmentDestination({actor,verify,signal,sign,transport,request,catalog});
  const cfg=index.get(d.destinationId);if(!cfg)return fail();
  const common={p_request:request,p_destination:d.destinationId,p_mode:d.mode,p_fingerprint:d.fingerprint};
  async function call(op:WorkflowSignedOperation,extra:Record<string,unknown>={}){
   await live();const proof=await sign(op,actor,{...common,...extra});
   if(signal.aborted||proof.operation!=='workflow.'+op)return fail();
   const result=await transport(proof,signal);await live();return result;
  }
  function parse(raw:unknown){return parseWorkflowMultipartWork(raw,request,actor,[d]);}
  async function work(sid:string){
   if(!storageId(sid))return fail();
   const w=parse(await call('multipartWork',{p_attempt:sid}));
   if(w.claim.attemptId!==sid)return fail();return w;
  }
  // Inner lane only permits the existing B2 adapter's exact read operations
  // and ONE mutation after successful spend. No cleanup/recovery/list-all.
  async function dispatch(w:Work,sequence:number,part:PartIntent|null,bytes?:Uint8Array){
   if(!w.dispatchable||w.unresolvedSequence!==null||w.generation!==null)return fail();
   const c=w.claim,op=randomUUID(),expected=sequence===1?'b2_start_large_file':sequence===4?'b2_finish_large_file':'b2_upload_part';
   const intent=mac(['tw-workflow-multipart-intent-v1',actor,c,sequence,op,w.providerId,part,sequence===4?w.intents:null]);
   if(await call('multipartSpend',{p_attempt:c.attemptId,p_operation:op,p_sequence:sequence,p_intent:intent,p_part_sha1:part?.sha1??null,p_part_sha256:part?.sha256??null})!==true)return fail();
   await live();if(c.expiresAt<=Date.now())return fail();
   let forwarded=false,closed=false,count=0;
   const objectName=cfg.prefix+cfg.destinationId+'/'+c.objectId;
   const lane:typeof fetch=async(input,init)=>{
    if(closed||signal.aborted||typeof input!=='string'||!init||init.signal?.aborted||++count>24||forwarded)return fail();
    const u=new URL(input),method=init.method??'GET',p=u.pathname.split('/'),action=p[3];
    if(u.protocol!=='https:'||u.username||u.password||u.port||u.search||u.hash||init.cache!=='no-store'||!['manual','error'].includes(init.redirect??''))return fail();
    if(method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!init.body){}
    else if(method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&typeof init.body==='string'&&new TextEncoder().encode(init.body).byteLength<=65536){
     const v=JSON.parse(init.body);
     if(action==='b2_list_buckets'){}
     else if(action==='b2_list_unfinished_large_files'){if(v.bucketId!==cfg.bucketId||v.namePrefix!==objectName||v.maxFileCount!==10)return fail();}
     else if(action==='b2_list_file_versions'){if(v.bucketId!==cfg.bucketId||v.prefix!==objectName||v.maxFileCount!==10)return fail();}
     else if(action==='b2_list_parts'||action==='b2_get_upload_part_url'){
      if(!opaque(w.providerId)||v.fileId!==w.providerId||action==='b2_get_upload_part_url'&&(sequence!==2&&sequence!==3))return fail();
     }else if(action===expected&&action==='b2_start_large_file'){
      if(v.bucketId!==cfg.bucketId||v.fileName!==objectName||v.contentType!=='application/octet-stream'||v.fileInfo?.tw_session_id!==c.attemptId||v.fileInfo?.tw_sha256!==c.sha256)return fail();
      forwarded=true;
     }else if(action===expected&&action==='b2_finish_large_file'){
      if(v.fileId!==w.providerId||JSON.stringify(v.partSha1Array)!==JSON.stringify(w.intents.map(i=>i.sha1)))return fail();forwarded=true;
     }else return fail();
    }else if(method==='POST'&&expected==='b2_upload_part'&&/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)&&p.length===6&&p[1]==='b2api'&&p[2]==='v4'&&action===expected&&p[4]===w.providerId&&opaque(p[5])&&part&&bytes&&init.body instanceof Uint8Array){
     const h=new Headers(init.headers);
     if(init.body.byteLength!==part.bytes||createHash('sha256').update(init.body).digest('hex')!==part.sha256||h.get('x-bz-part-number')!==String(part.partNumber)||h.get('x-bz-content-sha1')!==part.sha1||h.get('content-length')!==String(part.bytes))return fail();
     forwarded=true;
    }else return fail();
    const response=await providerHttp(input,{...init,redirect:'manual',cache:'no-store'});
    if(signal.aborted||response.status>=300&&response.status<400){void response.body?.cancel().catch(()=>{});return fail();}
    return response;
   };
   try{
    const adapter=createB2MultipartStore(byosTransferAdapterConfig(cfg),lane);
    const target:MultipartTarget={sessionId:c.attemptId,objectId:c.objectId,destinationId:c.destinationId,bytes:c.bytes,partBytes:w.progress.partBytes,partCount:w.progress.partCount,sha256:c.sha256,expiresAt:c.expiresAt};
    let provider:string,result:unknown;
    if(sequence===1){const x=await adapter.start(target,signal);if(x.objectId!==c.objectId)return fail();provider=x.providerId;result=x;}
    else{
     if(!opaque(w.providerId))return fail();provider=w.providerId;
     const ref={objectId:c.objectId,providerId:provider};
     if(sequence===4){const x=await adapter.finish(target,ref,w.intents,signal);if(x.objectId!==c.objectId||x.generation!==provider)return fail();result=x;}
     else {if(!part||!bytes)return fail();result=await adapter.uploadPart(target,ref,part,bytes,signal);}
    }
    if(!forwarded||!opaque(provider)||signal.aborted)return fail();
    if(await call('multipartObserve',{p_attempt:c.attemptId,p_operation:op,p_intent:intent,p_provider:provider,p_result:mac(['tw-workflow-multipart-result-v1',intent,provider,result])})!==true)return fail();
    const after=await work(c.attemptId);
    if(JSON.stringify(after.claim)!==JSON.stringify(c)||after.providerId!==provider||after.unresolvedSequence!==null||
     (sequence===1&&after.progress.state!=='uploading')||
     (sequence===2||sequence===3)&&JSON.stringify(after.intents[sequence-2])!==JSON.stringify(part)||
     sequence===4&&after.generation!==provider)return fail();
    return after;
   }finally{closed=true;}
  }
  return {d,cfg,call,parse,work,dispatch};
 }
 return Object.freeze({
  collector(length:number){if(used)return fail();return owned.collector(length);},
  begin:()=>once(async()=>{
   const c=await context(),raw=await c.call('multipartDiscover');
   let w:Work;
   if(raw===null){const p=parseMultipartProgress(await c.call('multipartClaim'));w=await c.work(p.sessionId);}
   else w=c.parse(raw);
   if(w.progress.state!=='start_pending'||!w.dispatchable)return progress(w);
   return progress(await c.dispatch(w,1,null));
  }),
  status:(sid:string)=>once(async()=>{const c=await context();return progress(await c.work(sid));}),
  uploadPart:(sid:string,partNumber:number,handle:OwnedBody)=>once(async()=>{
   const bytes=owned.consume(handle);
   try{
    const c=await context(),w=await c.work(sid),g=partGeometry(w.progress,partNumber);
    if(bytes.byteLength!==g.bytes)return fail();
    const part=parsePartIntent({...g,sha1:createHash('sha1').update(bytes).digest('hex'),sha256:createHash('sha256').update(bytes).digest('hex')},w.progress);
    if(partNumber<=w.intents.length){if(JSON.stringify(part)!==JSON.stringify(w.intents[partNumber-1]))return fail();return progress(w);}
    if(!w.dispatchable||w.progress.state!=='uploading'||partNumber!==w.intents.length+1)return fail();
    return progress(await c.dispatch(w,partNumber+1,part,bytes));
   }finally{bytes.fill(0);}
  }),
  finish:(sid:string)=>once(async()=>{
   const c=await context(),w=await c.work(sid);
   if(w.generation!==null||w.unresolvedSequence!==null)return progress(w);
   if(!w.dispatchable||w.progress.state!=='uploading'||w.intents.length!==w.progress.partCount)return fail();
   const after=await c.dispatch(w,4,null);return progress(after);
  }),
  commit:(sid:string)=>once(async()=>{
   const c=await context(),w=await c.work(sid);
   if(!opaque(w.generation)||w.unresolvedSequence!==null)return fail();
   const store=createB2PrivateStore(byosTransferAdapterConfig(c.cfg),providerHttp);
   const publish=createWorkflowMultipartPublication({actor,verify,manifest:[c.d],signal,
    work:async(_q,id)=>c.call('multipartWork',{p_attempt:id}),
    storedTarget:async(_q,id)=>c.call('multipartStoredTarget',{p_attempt:id}),
    publish:async(_q,id,generation,bytes,sha256,mime)=>c.call('multipartPublish',{p_attempt:id,p_generation:generation,p_bytes:bytes,p_sha256:sha256,p_mime:mime}),
    resolveReader:id=>id===w.claim.destinationId?{destinationId:id,reader:ref=>{
     if(ref.objectId!==w.claim.objectId||ref.generation!==w.generation)return fail();return store.reader(ref);
    }}:undefined});
   return publish(request,sid);
  })
 });
}
