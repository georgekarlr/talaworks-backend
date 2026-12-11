// Closed positive-only inspection. Uses existing B2 read/reconcile
// methods; the inner HTTP lane cannot mutate or delete provider objects.
import {createHash,createHmac} from 'node:crypto';
import {createB2Access,boundedJson,createB2PrivateStore} from './b2-private-store.ts';
import {createB2MultipartStore,type MultipartTarget} from './b2-multipart-store.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig,destinationFingerprint,type ByosTransferConfig,type RuntimeDestination} from './destination-manifest.ts';
import {parseWorkflowRecoveryCommand,parseWorkflowRecoveryWork} from './workflow-attachment-recovery-contract.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {createWorkflowProofSigner,WorkflowSignedCall,WorkflowSignedOperation} from './workflow-attachment-signed-contract.ts';
import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_RECOVERY_UNCONFIRMED');};
const opaque=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);
type Config=Readonly<{actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;signal:AbortSignal;managed:readonly ByosTransferConfig[];byos:readonly ByosTransferConfig[];
 intentKey:Uint8Array;sign:ReturnType<typeof createWorkflowProofSigner>;transport:(call:WorkflowSignedCall,signal:AbortSignal)=>Promise<unknown>;providerHttp:typeof fetch}>;
export function createWorkflowRecoveryInspection(config:Config){
 const actor=Object.freeze({...config.actor}),{verify,signal,sign,transport,providerHttp}=config;
 if(!storageId(actor.principalId)||!storageId(actor.sessionId)||!(config.intentKey instanceof Uint8Array)||config.intentKey.length!==32||config.intentKey.every(x=>x===0)||signal.aborted)return fail();
 const key=new Uint8Array(config.intentKey),catalog:RuntimeDestination[]=[],index=new Map<string,ByosTransferConfig>();
 if(!Array.isArray(config.managed)||!Array.isArray(config.byos)||config.managed.length+config.byos.length>1024)return fail();
 for(const mode of ['talaworks_managed','byos'] as const)for(const raw of mode==='byos'?config.byos:config.managed){
  const d=Object.freeze(parseScopedByosKeyConfig(raw));if(index.has(d.destinationId))return fail();
  index.set(d.destinationId,d);catalog.push(Object.freeze({destinationId:d.destinationId,mode,fingerprint:destinationFingerprint(mode,d)}));
 }
 let used=false;
 async function live(){const a=await verify();if(signal.aborted||a.principalId!==actor.principalId||a.sessionId!==actor.sessionId)return fail();}
 async function call(op:WorkflowSignedOperation,q:unknown){
  await live();const proof=await sign(op,actor,{p_request:q});if(proof.operation!=='workflow.'+op||signal.aborted)return fail();
  const raw=await transport(proof,signal);await live();return raw;
 }
 async function once<T>(fn:()=>Promise<T>){if(used||signal.aborted)return fail();used=true;try{return await fn();}finally{key.fill(0);}}
 return Object.freeze({
  approve:(raw:unknown)=>once(async()=>{
   const q=parseWorkflowRecoveryCommand('recoveryApprove',raw),v=await call('recoveryApprove',q);
   if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!=='jobId,status')return fail();
   const result=v as Record<string,unknown>;
   if(!storageId(result.jobId)||result.status!=='approved-held')return fail();
   return Object.freeze({jobId:result.jobId,status:'approved-held' as const});
  }),
  inspect:(jobId:string,recheck=false)=>once(async()=>{
   if(!storageId(jobId))return fail();
   let assertionId=crypto.randomUUID(),raw:unknown;
   if(recheck){
    const response=await call('recoveryRecheckOpen',{jobId});
    if(!response||typeof response!=='object'||Array.isArray(response)||Object.keys(response).sort().join(',')!=='assertionId,work')return fail();
    const v=response as Record<string,unknown>;if(!storageId(v.assertionId))return fail();
    assertionId=v.assertionId;raw=v.work;
   }else raw=await call('recoveryOpen',{jobId,assertionId});
   const w=parseWorkflowRecoveryWork(raw,jobId,catalog),d=index.get(w.destinationId);
   if(!d)return fail();
   const cfg=byosTransferAdapterConfig(d),name=d.prefix+d.destinationId+'/'+w.objectId,op=w.operation;
   let provider:string|undefined,closed=false,calls=0;
   const lane:typeof fetch=async(input,init)=>{
    if(closed||signal.aborted||Date.now()>=w.jobExpiresAt||typeof input!=='string'||!init||init.signal?.aborted||++calls>24)return fail();
    const u=new URL(input),method=init.method??'GET',p=u.pathname.split('/');
    if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash||init.cache!=='no-store'||!['manual','error'].includes(init.redirect??''))return fail();
    if(method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search&&!init.body){}
    else if(method==='GET'&&provider&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&[...u.searchParams.keys()].join(',')==='fileId'&&u.searchParams.get('fileId')===provider&&!init.body){}
    else if(method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&!u.search&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&typeof init.body==='string'&&new TextEncoder().encode(init.body).byteLength<=65536){
     const x=JSON.parse(init.body);
     if(p[3]==='b2_list_buckets'){}
     else if(p[3]==='b2_list_unfinished_large_files'){if(x.bucketId!==d.bucketId||x.namePrefix!==name||x.maxFileCount!==10)return fail();}
     else if(p[3]==='b2_list_file_versions'){if(x.bucketId!==d.bucketId||x.prefix!==name||x.maxFileCount!==10)return fail();}
     else if(p[3]==='b2_list_parts'){if(op.action!=='part'||x.fileId!==op.providerId||x.startPartNumber!==w.part?.partNumber||x.maxPartCount!==1)return fail();}
     else if(p[3]==='b2_get_file_info'){if(op.action!=='finish'||x.fileId!==op.providerId)return fail();}
     else return fail();
    }else return fail();
    const response=await providerHttp(input,{...init,redirect:'manual',cache:'no-store'});
    if(signal.aborted||response.status>=300&&response.status<400){void response.body?.cancel().catch(()=>{});return fail();}
    return response;
   };
   async function verifyObject(id:string){
    provider=id;
    const store=createB2PrivateStore(cfg,lane),h=createHash('sha256');let n=0;
    for await(const chunk of store.reader({objectId:w.objectId,generation:id}).read(w.objectId,w.bytes,signal)){
     if(signal.aborted||Date.now()>=w.jobExpiresAt||n+chunk.length>w.bytes)return fail();n+=chunk.length;h.update(chunk);
    }
    if(n!==w.bytes||h.digest('hex')!==w.sha256)return fail();
   }
   try{
    let evidence:unknown;
    if(w.kind==='single'){
     const access=createB2Access(cfg,lane,false,true),a=await access.authorize(signal);
     const post=(action:string,body:Record<string,unknown>)=>access.request(a.api+'/b2api/v4/'+action,{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},signal).then(boundedJson);
     const unfinished=await post('b2_list_unfinished_large_files',{bucketId:d.bucketId,namePrefix:name,maxFileCount:10});
     const versions=await post('b2_list_file_versions',{bucketId:d.bucketId,prefix:name,maxFileCount:10});
     if(!Array.isArray(unfinished?.files)||unfinished.files.length!==0||unfinished.nextFileId!==null||
      !Array.isArray(versions?.files)||versions.files.length!==1||versions.nextFileName!==null||versions.nextFileId!==null)return fail();
     const row=versions.files[0];
     if(row?.accountId!==a.accountId||row.bucketId!==d.bucketId||row.fileName!==name||row.action!=='upload'||row.contentLength!==w.bytes||!opaque(row.fileId))return fail();
     await verifyObject(row.fileId);evidence={kind:'verified-object',bytes:w.bytes,sha256:w.sha256};
    }else{
     if(typeof w.partBytes!=='number'||typeof w.partCount!=='number')return fail();
     const target:MultipartTarget={sessionId:w.attemptId,objectId:w.objectId,destinationId:w.destinationId,bytes:w.bytes,partBytes:w.partBytes,partCount:w.partCount,sha256:w.sha256,expiresAt:w.expiresAt};
     const adapter=createB2MultipartStore(cfg,lane);
     if(op.action==='start'){
      const x=await adapter.reconcileStart(target,signal);if(x.objectId!==w.objectId||!opaque(x.providerId))return fail();provider=x.providerId;evidence=x;
     }else{
      if(!opaque(op.providerId))return fail();provider=op.providerId;const ref={objectId:w.objectId,providerId:provider};
      if(op.action==='part'&&w.part)evidence=await adapter.reconcilePart(target,ref,w.part,signal);
      else if(op.action==='finish'){
       const x=await adapter.reconcileFinished(target,ref,signal);if(x.objectId!==w.objectId||x.generation!==provider)return fail();
       await verifyObject(provider);evidence={kind:'verified-object',bytes:w.bytes,sha256:w.sha256};
      }else return fail();
     }
    }
    if(!opaque(provider)||signal.aborted||Date.now()>=w.jobExpiresAt)return fail();
    const evidenceDigest=createHmac('sha256',key).update(JSON.stringify(['tw-workflow-recovery-positive-v1',jobId,assertionId,w.attemptId,w.destinationId,op,provider,evidence])).digest('hex');
    if(await call(recheck?'recoveryRecheckObserve':'recoveryObserve',{jobId,assertionId,operationId:op.operationId,intentDigest:op.intentDigest,providerId:provider,evidenceDigest})!==true)return fail();
    return Object.freeze({status:'observed-held' as const});
   }finally{closed=true;}
  })
 });
}
