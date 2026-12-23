// Server-side provisioning precondition, not a provider usage meter or
// a browser endpoint. Do not run against an existing destination.
import {createB2Access,boundedJson} from './b2-private-store.ts';
import {parseScopedByosKeyConfig,managedTransferConfig,byosTransferAdapterConfig,destinationFingerprint,type DestinationMode,type RuntimeDestination} from './destination-manifest.ts';
const fail=():never=>{throw Error('NEW_STORAGE_DESTINATION_NOT_READY');};
export async function prepareNewStorageDestination(mode:DestinationMode,raw:unknown,expected:RuntimeDestination,signal:AbortSignal,http:typeof fetch){
 if(!['talaworks_managed','byos'].includes(mode)||!expected||signal.aborted||typeof http!=='function')return fail();
 const config=Object.freeze(parseScopedByosKeyConfig(raw));
 const fingerprint=destinationFingerprint(mode,config);
 if(expected.destinationId!==config.destinationId||expected.mode!==mode||expected.fingerprint!==fingerprint)return fail();
 // Check the managed folder with a fixed read-only sequence. Extra capabilities
 // cannot select provider operations. External storage keeps its strict key policy.
 const access=createB2Access(mode==='talaworks_managed'?managedTransferConfig(config):byosTransferAdapterConfig(config),http,false,true);
 try{
  const a=await access.authorize(signal),prefix=config.prefix+config.destinationId+'/';
  async function list(method:'b2_list_file_versions'|'b2_list_unfinished_large_files',body:Record<string,unknown>){
   const r=await access.request(a.api+'/b2api/v4/'+method,{method:'POST',headers:{Authorization:a.auth,'Content-Type':'application/json'},body:JSON.stringify(body)},signal);
   return boundedJson(r);
  }
  const v=await list('b2_list_file_versions',{bucketId:config.bucketId,prefix,maxFileCount:1});
  if(!Array.isArray(v?.files)||v.files.length!==0||v.nextFileName!==null||v.nextFileId!==null)return fail();
  const u=await list('b2_list_unfinished_large_files',{bucketId:config.bucketId,namePrefix:prefix,maxFileCount:1});
  if(!Array.isArray(u?.files)||u.files.length!==0||u.nextFileId!==null||signal.aborted)return fail();
  // Empty namespace is not proof of exclusive ownership, future immutability
  // or safe cleanup. Operator must establish exclusive writer and retention
  // policy independently. No verified_at update or enablement here.
  return Object.freeze({destinationId:config.destinationId,mode,fingerprint,namespaceEmpty:true as const});
 }catch{return fail();}
}
