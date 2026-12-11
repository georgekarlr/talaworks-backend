// Source-only single D3 transfer composition. The only exposed write
// operation owns the bytes, selection, spend, provider response and readback.
import {createHash,createHmac,randomUUID} from 'node:crypto';
import {createB2PrivateStore} from './b2-private-store.ts';
import {parseScopedByosKeyConfig,destinationFingerprint,byosTransferAdapterConfig,type RuntimeDestination,type ByosTransferConfig} from './destination-manifest.ts';
import {createSelectedWorkflowAttachmentRuntime} from './workflow-attachment-destination-selector.ts';
import {createOwnedBodyBoundary,type OwnedBody} from './owned-binary-body.ts';
import {WORKFLOW_SINGLE_LIMIT} from './workflow-attachment-transaction-contract.ts';
import {parseWorkflowTransferRequest} from './workflow-attachment-contract.ts';
import type {PrivateObjectStore,ObjectGeneration} from './private-object-store.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {createWorkflowProofSigner,WorkflowSignedCall} from './workflow-attachment-signed-contract.ts';
const fail=():never=>{throw Error('WORKFLOW_TRANSFER_UNCONFIRMED');};
const sha=(v:Uint8Array)=>createHash('sha256').update(v).digest('hex');
type Config=Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;request:unknown;signal:AbortSignal;
 managed:readonly ByosTransferConfig[];byos:readonly ByosTransferConfig[];
 intentKey:Uint8Array;sign:ReturnType<typeof createWorkflowProofSigner>;
 transport:(call:WorkflowSignedCall,signal:AbortSignal)=>Promise<unknown>;
 providerHttp:typeof fetch;
}>;
export function createWorkflowSingleTransfer(config:Config){
 const {signal,verify,sign,transport,providerHttp}=config;
 const actor=Object.freeze({...config.actor}),request=parseWorkflowTransferRequest(config.request);
 if(!(config.intentKey instanceof Uint8Array)||config.intentKey.length!==32||config.intentKey.every(x=>x===0)||
 signal.aborted||typeof providerHttp!=='function'||!Array.isArray(config.managed)||!Array.isArray(config.byos)||
 config.managed.length+config.byos.length<1||config.managed.length+config.byos.length>1024)return fail();
 const key=new Uint8Array(config.intentKey);
 const catalog:RuntimeDestination[]=[],index=new Map<string,Readonly<ByosTransferConfig>>();
 for(const mode of ['talaworks_managed','byos'] as const){
  for(const raw of mode==='byos'?config.byos:config.managed){
   const d=Object.freeze(parseScopedByosKeyConfig(raw));
   if(index.has(d.destinationId))return fail();
   index.set(d.destinationId,d);
   catalog.push(Object.freeze({destinationId:d.destinationId,mode,fingerprint:destinationFingerprint(mode,d)}));
  }
 }
 const ownership=createOwnedBodyBoundary(fail);
 let used=false;
 const mac=(x:unknown)=>createHmac('sha256',key).update(JSON.stringify(x)).digest('hex');
 return Object.freeze({
  collector(length:number){
   if(used||length>WORKFLOW_SINGLE_LIMIT)return fail();
   return ownership.collector(length);
  },
  async transfer(handle:OwnedBody){
   if(used||signal.aborted)return fail();used=true;
   const bytes=ownership.consume(handle);
   try{
    let store:PrivateObjectStore|undefined,ref:ObjectGeneration|undefined;
    let pinnedName:string|undefined,writeAuthorized=false,forwarded=false,closed=false,count=0;
    // Existing B2 adapter requests redirect:error; the outer request-bound
    // lane forces manual redirect handling and rejects redirects explicitly.
    const scopedHttp:typeof fetch=async(input,init)=>{
     if(closed||signal.aborted||init?.signal?.aborted||typeof input!=='string'||!init||
      !['error','manual'].includes(init.redirect??'')||init.cache!=='no-store'||++count>24)return fail();
     const u=new URL(input),method=init.method??'GET',p=u.pathname.split('/');
     if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash)return fail();
     const auth=method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search&&!init.body;
     const api=method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&!u.search&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&
      typeof init.body==='string'&&new TextEncoder().encode(init.body).byteLength<=65536&&
      (p[3]==='b2_list_buckets'||writeAuthorized&&!forwarded&&p[3]==='b2_get_upload_url');
     const read=method==='GET'&&!!ref&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
      [...u.searchParams.keys()].join(',')==='fileId'&&u.searchParams.get('fileId')===ref.generation&&!init.body;
     if(!auth&&!api&&!read){
      if(!writeAuthorized||forwarded||!pinnedName||method!=='POST'||!/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)||
       p[1]!=='b2api'||p[2]!=='v4'||p[3]!=='b2_upload_file'||!(init.body instanceof Uint8Array)||
       init.body.byteLength!==bytes.byteLength||sha(init.body)!==sha(bytes))return fail();
      const h=new Headers(init.headers);
      if(h.get('x-bz-file-name')!==encodeURIComponent(pinnedName)||h.get('content-length')!==String(bytes.byteLength)||
       h.get('content-type')!=='application/octet-stream'||h.get('x-bz-content-sha1')!==createHash('sha1').update(bytes).digest('hex'))return fail();
      // The existing B2 adapter additionally checks the exact returned bucket
      // upload URL and authorization, before it invokes this narrow lane.
      forwarded=true;
     }
     const response=await providerHttp(input,{...init,redirect:'manual',cache:'no-store'});
     if(signal.aborted||response.status>=300&&response.status<400){void response.body?.cancel().catch(()=>{});return fail();}
     return response;
    };
    try{
     const runtime=await createSelectedWorkflowAttachmentRuntime({actor,verify,request,signal,sign,transport,catalog,
      resolveReader:(id)=>store&&ref&&store.destinationId===id?Object.freeze({destinationId:id,reader:(target:ObjectGeneration)=>{
       if(!ref||target.objectId!==ref.objectId||target.generation!==ref.generation)return fail();
       return store!.reader(target);
      }}):undefined});
     const claim=await runtime.claim(),d=index.get(claim.destinationId);
     if(!d||destinationFingerprint(claim.mode,d)!==claim.fingerprint||bytes.byteLength!==claim.bytes||sha(bytes)!==claim.sha256||signal.aborted)return fail();
     pinnedName=d.prefix+d.destinationId+'/'+claim.objectId;
     store=createB2PrivateStore(byosTransferAdapterConfig(d),scopedHttp);
     const operationId=randomUUID();
     const intent=Object.freeze({attemptId:claim.attemptId,operationId,
      intentDigest:mac(['tw-workflow-single-intent-v1',actor,claim.request,claim.attemptId,claim.destinationId,claim.mode,claim.fingerprint,claim.objectId,claim.bytes,claim.sha256,claim.mime,claim.expiresAt,operationId])});
     await runtime.spend(intent); // only committed true permits the write
     if(signal.aborted||claim.expiresAt<=Date.now())return fail();
     writeAuthorized=true;
     const reservation={objectId:claim.objectId,expectedBytes:claim.bytes,expectedSha256:claim.sha256,
      expectedMime:claim.mime,allowedMimeTypes:[claim.mime],expiresAt:claim.expiresAt};
     const observed=await store.put(reservation,bytes,signal);
     writeAuthorized=false;
     if(!forwarded||observed.objectId!==claim.objectId||typeof observed.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(observed.generation)||signal.aborted)return fail();
     ref=Object.freeze({...observed});
     await runtime.observe({ ...intent,destinationId:claim.destinationId,generation:ref.generation,
      resultDigest:mac(['tw-workflow-single-result-v1',intent,claim.destinationId,ref.objectId,ref.generation,claim.bytes,claim.sha256]) });
     // Publication preparation independently reads exact generation and
     // rechecks the durable target; no raw provider result leaves this method.
     return await runtime.publish();
    }finally{closed=true;}
   }catch{return fail();}finally{bytes.fill(0);key.fill(0);}
  }
 });
}
