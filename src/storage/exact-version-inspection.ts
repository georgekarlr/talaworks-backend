// A complete inventory result is evidence about the current object only.
// It cannot establish whether a prior deletion was acknowledged.
import {createHash} from 'node:crypto';
import {createB2Access,boundedJson} from './b2-private-store.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig,destinationFingerprint,type DestinationMode} from './destination-manifest.ts';

export type RemovalScope=Readonly<{
 jobId:string;dispatchId:string;attemptId:string;destinationId:string;fingerprint:string;
 mode:DestinationMode;objectId:string;generation:string;bytes:number;
}>;
export type RecheckTarget=RemovalScope&Readonly<{inspectUntil:number}>&(
 Readonly<{state:'acknowledged';acknowledgedAt:string}>|Readonly<{state:'unconfirmed';acknowledgedAt:null}>
);
type Access=ReturnType<typeof createB2Access>;
const fail=():never=>{throw Error('REMOVAL_UNCONFIRMED');};
export const validId=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);

export function validRemovalScope(w:RemovalScope){
 return [w.jobId,w.dispatchId,w.attemptId,w.objectId,w.destinationId].every(validId)&&
  (w.mode==='byos'||w.mode==='talaworks_managed')&&
  typeof w.fingerprint==='string'&&/^[0-9a-f]{64}$/.test(w.fingerprint)&&
  typeof w.generation==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(w.generation)&&
  Number.isSafeInteger(w.bytes)&&w.bytes>=1&&w.bytes<=10485760;
}

export function removalScopeMatches(w:RemovalScope,destinationId:string,fingerprint:string,mode:DestinationMode){
 return validRemovalScope(w)&&w.destinationId===destinationId&&w.mode===mode&&w.fingerprint===fingerprint;
}

export function observationDigest(w:RemovalScope){
 return createHash('sha256').update(JSON.stringify(['tw-removal-observed-v3',w.jobId,w.dispatchId,
  w.attemptId,w.destinationId,w.fingerprint,w.objectId,w.generation,w.bytes])).digest('hex');
}

export async function inspectVersion(access:Access,auth:Awaited<ReturnType<Access['authorize']>>,
 w:RemovalScope,signal:AbortSignal){
 const name=access.objectName(w.objectId);
 const post=async(method:string,body:Record<string,unknown>)=>boundedJson(await access.request(
  auth.api+'/b2api/v4/'+method,{method:'POST',headers:{Authorization:auth.auth,'Content-Type':'application/json'},
   body:JSON.stringify(body)},signal));
 const versions=await post('b2_list_file_versions',{bucketId:access.bucketId,prefix:name,maxFileCount:10});
 const unfinished=await post('b2_list_unfinished_large_files',{bucketId:access.bucketId,namePrefix:name,maxFileCount:10});
 if(!Array.isArray(versions?.files)||versions.files.length>1||versions.nextFileName!==null||versions.nextFileId!==null||
    !Array.isArray(unfinished?.files)||unfinished.files.length!==0||unfinished.nextFileId!==null||signal.aborted)return fail();
 if(versions.files.length===0)return 'absent' as const;
 const file=versions.files[0];
 if(file?.accountId!==auth.accountId||file.bucketId!==access.bucketId||file.fileName!==name||
    file.fileId!==w.generation||file.action!=='upload'||file.contentLength!==w.bytes)return fail();
 return 'exact' as const;
}

// Inventory-only credentials. The capability check rejects write and delete keys.
export function createRemovalInspection(config:unknown,mode:DestinationMode,http:typeof fetch){
 if(!['byos','talaworks_managed'].includes(mode)||typeof http!=='function')return fail();
 const dest=Object.freeze(parseScopedByosKeyConfig(config)),fingerprint=destinationFingerprint(mode,dest);
 const access=createB2Access(byosTransferAdapterConfig(dest),http,false,false,false,true);
 return async(input:RecheckTarget,signal:AbortSignal)=>{
  try{
   const w=Object.freeze({...input});
   if(!removalScopeMatches(w,dest.destinationId,fingerprint,mode)||!Number.isSafeInteger(w.inspectUntil)||
      Date.now()>=w.inspectUntil||signal.aborted)return fail();
   const auth=await access.authorize(signal);
   if(Date.now()>=w.inspectUntil||signal.aborted)return fail();
   const result=await inspectVersion(access,auth,w,signal);
   if(signal.aborted||Date.now()>=w.inspectUntil)return fail();
   return result;
  }catch{return 'inconclusive' as const;}
 };
}
