// Unmounted cleanup-only adapter, independent of the upload worker.
// No default network transport, no deletion of unknown versions, no retries.
import {createHash} from 'node:crypto';
import {createB2Access} from './b2-private-store.ts';
import {storageJsonRequest} from './storage-json-response.ts';
import {parseScopedByosKeyConfig,destinationFingerprint,byosTransferAdapterConfig,type RuntimeDestination} from './destination-manifest.ts';
import type {parseWorkflowRemovalTarget} from './workflow-attachment-terminal-removal.ts';
type Target=ReturnType<typeof parseWorkflowRemovalTarget>;
const fail=():never=>{throw Error('WORKFLOW_REMOVAL_UNCONFIRMED');};
export function createWorkflowPositiveRemovalAdapter(input:Readonly<{
 destination:RuntimeDestination;cleanupConfig:unknown;http:typeof fetch;
 // Trusted deployment-specific barrier, NOT a browser boolean or expiry.
 verifyQuiescence:(target:Target,signal:AbortSignal)=>Promise<string>;
}>){
 const cfg=Object.freeze(parseScopedByosKeyConfig(input.cleanupConfig)),d=Object.freeze({...input.destination});
 if(cfg.destinationId!==d.destinationId||destinationFingerprint(d.mode,cfg)!==d.fingerprint||
 typeof input.http!=='function'||typeof input.verifyQuiescence!=='function')return fail();
 let used=false;
 return async(target:Target,signal:AbortSignal)=>{
  if(used||signal.aborted||target.destinationId!==d.destinationId||target.mode!==d.mode||target.fingerprint!==d.fingerprint)return fail();
  used=true;
  const t=Object.freeze({...target}),deadline=AbortSignal.any([signal,AbortSignal.timeout(90000)]);
  const name=cfg.prefix+cfg.destinationId+'/'+t.objectId;
  let count=0,deleted=false,closed=false,prechecked=false;
  function live(){if(closed||deadline.aborted||Date.now()>=t.expiresAt)return fail();}
  const quiescenceProofs:string[]=[];
  async function quiescent(){live();const proof=await input.verifyQuiescence(t,deadline);if(!/^[a-f0-9]{64}$/.test(proof)||quiescenceProofs.includes(proof))return fail();quiescenceProofs.push(proof);live();}
  const lane:typeof fetch=async(url,init)=>{
   live();
   if(++count>8||typeof url!=='string'||!init||init.signal?.aborted||init.cache!=='no-store'||init.redirect!=='error')return fail();
   const u=new URL(url),method=init.method??'GET',p=u.pathname.split('/');
   if(u.protocol!=='https:'||u.username||u.password||u.port||u.search||u.hash)return fail();
   if(method==='GET'&&u.hostname==='api.backblazeb2.com'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!init.body){}
   else if(method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&typeof init.body==='string'&&new TextEncoder().encode(init.body).byteLength<=4096){
    const q=JSON.parse(init.body),keys=Object.keys(q).sort().join(',');
    if(p[3]==='b2_list_buckets'){
     if(keys!=='accountId,bucketId'||q.accountId!==cfg.accountId||q.bucketId!==cfg.bucketId)return fail();
    }else if(p[3]==='b2_list_file_versions'){
     if(keys!=='bucketId,maxFileCount,prefix'||q.bucketId!==cfg.bucketId||q.prefix!==name||q.maxFileCount!==10)return fail();
    }else if(p[3]==='b2_list_unfinished_large_files'){
     if(keys!=='bucketId,maxFileCount,namePrefix'||q.bucketId!==cfg.bucketId||q.namePrefix!==name||q.maxFileCount!==10)return fail();
    }else if(p[3]==='b2_cancel_large_file'){
     if(t.kind!=='unfinished'||!prechecked||deleted||keys!=='fileId'||q.fileId!==t.generation)return fail();
     await quiescent();deleted=true;
    }else if(p[3]==='b2_delete_file_version'){
     if(t.kind!=='final'||!prechecked||deleted||keys!=='fileId,fileName'||q.fileId!==t.generation||q.fileName!==name)return fail();
     await quiescent();deleted=true;
    }else return fail();
   }else return fail();
   const requestDeadline=AbortSignal.any([deadline,...(init.signal?[init.signal]:[]),AbortSignal.timeout(15000)]);
   const value=await storageJsonRequest(input.http,url,init,65536,requestDeadline);
   live();return Response.json(value);
  };
  try{
   await quiescent();
   const access=createB2Access(byosTransferAdapterConfig(cfg),lane,true,false,t.kind==='unfinished'),a=await access.authorize(deadline);
   const post=(op:string,body:Record<string,unknown>)=>access.request(a.api+'/b2api/v4/'+op,{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},deadline).then(r=>r.json());
   function matches(f:Record<string,unknown>,action:'start'|'upload'){
    if(f?.accountId!==cfg.accountId||f.bucketId!==cfg.bucketId||f.fileName!==name||f.fileId!==t.generation||f.action!==action)return fail();
    if(action==='start'){
     const info=f.fileInfo;
     if(!info||typeof info!=='object'||Array.isArray(info)||Object.keys(info).sort().join(',')!=='tw_session_id,tw_sha256'||
      (info as Record<string,unknown>).tw_session_id!==t.attemptId||(info as Record<string,unknown>).tw_sha256!==t.sha256||
      f.contentLength!==0||f.contentType!=='application/octet-stream'||f.contentSha1!=='none')return fail();
    }
   }
   async function inspect(expected:0|1){
    const v=await post('b2_list_file_versions',{bucketId:cfg.bucketId,prefix:name,maxFileCount:10});
    const u=await post('b2_list_unfinished_large_files',{bucketId:cfg.bucketId,namePrefix:name,maxFileCount:10});
    if(!Array.isArray(v?.files)||v.files.length>1||v.nextFileName!==null||v.nextFileId!==null||
     !Array.isArray(u?.files)||u.files.length>1||u.nextFileId!==null)return fail();
    if(expected===0){if(v.files.length!==0||u.files.length!==0)return fail();}
    else if(t.kind==='final'){
     if(v.files.length!==1||u.files.length!==0)return fail();matches(v.files[0],'upload');
    }else{
     if(u.files.length!==1)return fail();matches(u.files[0],'start');
     if(v.files.length===1)matches(v.files[0],'start');
    }
    live();
   }
   await inspect(1);prechecked=true;
   const ack=t.kind==='unfinished'?await post('b2_cancel_large_file',{fileId:t.generation}):await post('b2_delete_file_version',{fileName:name,fileId:t.generation});
   if(!deleted||ack?.fileName!==name||ack.fileId!==t.generation||t.kind==='unfinished'&&(ack.accountId!==cfg.accountId||ack.bucketId!==cfg.bucketId))return fail();
   await inspect(0);await quiescent();
   if(quiescenceProofs.length!==3)return fail();
   return Object.freeze({generation:t.generation,objectId:t.objectId,kind:t.kind,removalAcknowledged:true as const,exactAbsence:true as const,quiescenceDigest:createHash('sha256').update(JSON.stringify(quiescenceProofs)).digest('hex')});
  }finally{closed=true;}
 };
}
