// Private, single-use provider command. A durable spend is required first.
import {createB2Access,boundedJson} from './b2-private-store.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig,destinationFingerprint,type DestinationMode} from './destination-manifest.ts';
import {inspectVersion,observationDigest,removalScopeMatches,type RemovalScope} from './exact-version-inspection.ts';

export type SpentRemoval=RemovalScope&Readonly<{expiresAt:number}>;
export type RemovalObservation=Readonly<{status:'observed';digest:string}>|Readonly<{status:'unknown'}>;
const unknown=Object.freeze({status:'unknown' as const});

// Keep the existing applicant adapter and the checkpointed staff operation
// on the same validation, scope and one-use rules.
function createDeletion(config:unknown,mode:DestinationMode,http:typeof fetch){
 if(!['byos','talaworks_managed'].includes(mode)||typeof http!=='function')throw Error('REMOVAL_UNCONFIRMED');
 const dest=Object.freeze(parseScopedByosKeyConfig(config)),fingerprint=destinationFingerprint(mode,dest);
 const access=createB2Access(byosTransferAdapterConfig(dest),http,true);
 const consumed=new Set<string>();
 return async(input:SpentRemoval,signal:AbortSignal)=>{
  try{
   const w=Object.freeze({...input});
   if(!removalScopeMatches(w,dest.destinationId,fingerprint,mode)||!Number.isSafeInteger(w.expiresAt)||
      Date.now()>=w.expiresAt||signal.aborted||consumed.has(w.dispatchId)||consumed.size>=1024)return;
   consumed.add(w.dispatchId);
   const auth=await access.authorize(signal),name=access.objectName(w.objectId);
   if(await inspectVersion(access,auth,w,signal)!=='exact'||signal.aborted||Date.now()>=w.expiresAt)return;
   const result=await boundedJson(await access.request(auth.api+'/b2api/v4/b2_delete_file_version',{
    method:'POST',headers:{Authorization:auth.auth,'Content-Type':'application/json'},
    body:JSON.stringify({fileName:name,fileId:w.generation})},signal));
   if(result?.fileId!==w.generation||result?.fileName!==name||signal.aborted)return;
   return {target:w,check:()=>inspectVersion(access,auth,w,signal)};
  }catch{return;}
 };
}

export function createExactVersionRemoval(config:unknown,mode:DestinationMode,http:typeof fetch){
 const remove=createDeletion(config,mode,http);
 return async(input:SpentRemoval,signal:AbortSignal):Promise<RemovalObservation>=>{
  try{
   const ack=await remove(input,signal);
   if(!ack||await ack.check()!=='absent'||signal.aborted)return unknown;
   return Object.freeze({status:'observed' as const,digest:observationDigest(ack.target)});
  }catch{return unknown;}
 };
}

// This adapter only reports the exact response. It never returns settlement
// evidence. The separate read-only inspection must still confirm absence.
export function createOutputDeletion(config:unknown,mode:DestinationMode,http:typeof fetch){
 const remove=createDeletion(config,mode,http);
 return async(input:SpentRemoval,signal:AbortSignal)=>(await remove(input,signal))!==undefined;
}
