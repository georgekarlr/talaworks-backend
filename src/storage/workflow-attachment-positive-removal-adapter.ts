// Unmounted cleanup-only adapter, independent of the upload worker.
// No default network transport, no deletion of unknown versions, no retries.
import {createB2Access} from './b2-private-store.ts';
import {storageJsonRequest} from './storage-json-response.ts';
import {parseScopedByosKeyConfig,destinationFingerprint,byosTransferAdapterConfig,type RuntimeDestination} from './destination-manifest.ts';
import type {parseWorkflowRemovalTarget} from './workflow-attachment-terminal-removal.ts';
type Target=ReturnType<typeof parseWorkflowRemovalTarget>;
const fail=():never=>{throw Error('WORKFLOW_REMOVAL_UNCONFIRMED');};
export function createWorkflowPositiveRemovalAdapter(input:Readonly<{
 destination:RuntimeDestination;cleanupConfig:unknown;http:typeof fetch;
 // Trusted deployment-specific barrier, NOT a browser boolean or expiry.
 assertQuiescent:(target:Target,signal:AbortSignal)=>Promise<boolean>;
}>){
 const cfg=Object.freeze(parseScopedByosKeyConfig(input.cleanupConfig)),d=Object.freeze({...input.destination});
 if(cfg.destinationId!==d.destinationId||destinationFingerprint(d.mode,cfg)!==d.fingerprint||
 typeof input.http!=='function'||typeof input.assertQuiescent!=='function')return fail();
 let used=false;
 return async(target:Target,signal:AbortSignal)=>{
  if(used||signal.aborted||target.destinationId!==d.destinationId||target.mode!==d.mode||target.fingerprint!==d.fingerprint)return fail();
  used=true;
  const t=Object.freeze({...target}),deadline=AbortSignal.any([signal,AbortSignal.timeout(90000)]);
  const name=cfg.prefix+cfg.destinationId+'/'+t.objectId;
  let count=0,deleted=false,closed=false,prechecked=false;
  function live(){if(closed||deadline.aborted||Date.now()>=t.expiresAt)return fail();}
  async function quiescent(){live();if(await input.assertQuiescent(t,deadline)!==true)return fail();live();}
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
    }else if(p[3]==='b2_delete_file_version'){
     if(!prechecked||deleted||keys!=='fileId,fileName'||q.fileId!==t.generation||q.fileName!==name)return fail();
     await quiescent();deleted=true;
    }else return fail();
   }else return fail();
   const requestDeadline=AbortSignal.any([deadline,...(init.signal?[init.signal]:[]),AbortSignal.timeout(15000)]);
   const value=await storageJsonRequest(input.http,url,init,65536,requestDeadline);
   live();return Response.json(value);
  };
  try{
   await quiescent();
   const access=createB2Access(byosTransferAdapterConfig(cfg),lane,true),a=await access.authorize(deadline);
   const post=(op:string,body:Record<string,unknown>)=>access.request(a.api+'/b2api/v4/'+op,{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},deadline).then(r=>r.json());
   async function inspect(expected:0|1){
    const v=await post('b2_list_file_versions',{bucketId:cfg.bucketId,prefix:name,maxFileCount:10});
    if(!Array.isArray(v?.files)||v.files.length!==expected||v.nextFileName!==null||v.nextFileId!==null)return fail();
    if(expected===1){const f=v.files[0];if(f?.accountId!==cfg.accountId||f.bucketId!==cfg.bucketId||f.fileName!==name||f.fileId!==t.generation||f.action!=='upload')return fail();}
    const u=await post('b2_list_unfinished_large_files',{bucketId:cfg.bucketId,namePrefix:name,maxFileCount:10});
    if(!Array.isArray(u?.files)||u.files.length!==0||u.nextFileId!==null)return fail();
    live();
   }
   await inspect(1);prechecked=true;
   const ack=await post('b2_delete_file_version',{fileName:name,fileId:t.generation});
   if(!deleted||ack?.fileName!==name||ack.fileId!==t.generation)return fail();
   await inspect(0);await quiescent();
   return Object.freeze({generation:t.generation,objectId:t.objectId,deleteAcknowledged:true as const,exactAbsence:true as const});
  }finally{closed=true;}
 };
}
