// Inactive server-only exact-version deletion adapter. It accepts only
// an already committed one-use dispatch from the private administrative
// boundary. A successful observation is not entitlement to release capacity.
import {createHash} from 'node:crypto';
import {createB2Access,boundedJson} from './b2-private-store.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig,destinationFingerprint,type DestinationMode} from './destination-manifest.ts';
const fail=():never=>{throw Error('REMOVAL_UNCONFIRMED');};
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
export type SpentRemoval=Readonly<{jobId:string;dispatchId:string;attemptId:string;destinationId:string;fingerprint:string;mode:DestinationMode;objectId:string;generation:string;bytes:number;expiresAt:number}>;
export type RemovalObservation=Readonly<{status:'observed';digest:string}>|Readonly<{status:'unknown'}>;
export function createExactVersionRemoval(config:unknown,mode:DestinationMode,http:typeof fetch){
 if(!['byos','talaworks_managed'].includes(mode)||typeof http!=='function')return fail();
 const dest=Object.freeze(parseScopedByosKeyConfig(config)),fingerprint=destinationFingerprint(mode,dest);
 const access=createB2Access(byosTransferAdapterConfig(dest),http,true);
 const consumed=new Set<string>();
 return async(input:SpentRemoval,signal:AbortSignal):Promise<RemovalObservation>=>{
  try{
   const w=Object.freeze({...input});
   if(![w.jobId,w.dispatchId,w.attemptId,w.objectId].every(x=>typeof x==='string'&&uuid.test(x))||
   w.destinationId!==dest.destinationId||w.mode!==mode||w.fingerprint!==fingerprint||! /^[A-Za-z0-9._-]{1,512}$/.test(w.generation)||
   !Number.isSafeInteger(w.bytes)||w.bytes<1||w.bytes>10485760||!Number.isSafeInteger(w.expiresAt)||Date.now()>=w.expiresAt||signal.aborted||consumed.has(w.dispatchId))return {status:'unknown'};
   // The durable spend is authoritative across requests and isolates. This
   // process-local set only prevents repeat calls to the same adapter.
   if(consumed.size>=1024)return {status:'unknown'};
   consumed.add(w.dispatchId);
   const a=await access.authorize(signal),name=access.objectName(w.objectId);
   const post=async(method:string,body:Record<string,unknown>)=>boundedJson(await access.request(a.api+'/b2api/v4/'+method,{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},signal));
   async function observe(){
    const v=await post('b2_list_file_versions',{bucketId:dest.bucketId,prefix:name,maxFileCount:10});
    const u=await post('b2_list_unfinished_large_files',{bucketId:dest.bucketId,namePrefix:name,maxFileCount:10});
    if(!Array.isArray(v?.files)||v.files.length>1||v.nextFileName!==null||v.nextFileId!==null||!Array.isArray(u?.files)||u.files.length!==0||u.nextFileId!==null||signal.aborted)return fail();
    if(v.files.length===0)return 'absent' as const;
    const f=v.files[0];
    if(f.accountId!==a.accountId||f.bucketId!==dest.bucketId||f.fileName!==name||f.fileId!==w.generation||f.action!=='upload'||f.contentLength!==w.bytes)return fail();
    return 'exact' as const;
   }
   // Do not infer a previous successful deletion from a missing object.
   if(await observe()!=='exact'||signal.aborted||Date.now()>=w.expiresAt)return {status:'unknown'};
   const result=await post('b2_delete_file_version',{fileName:name,fileId:w.generation});
   if(result?.fileId!==w.generation||result?.fileName!==name||signal.aborted)return {status:'unknown'};
   if(await observe()!=='absent'||signal.aborted)return {status:'unknown'};
   return Object.freeze({status:'observed' as const,digest:createHash('sha256').update(JSON.stringify(['tw-removal-observed-v3',w.jobId,w.dispatchId,w.attemptId,w.destinationId,w.fingerprint,w.objectId,w.generation,w.bytes])).digest('hex')});
  }catch{return {status:'unknown'};}
 };
}
