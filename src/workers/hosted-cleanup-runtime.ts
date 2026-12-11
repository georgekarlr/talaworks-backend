// Private cleanup composition only. Never import into public API routing.
// No automatic cleanup, scheduled work, credential sharing or fallback.
import {createHttpCleanupRuntime,type HttpCleanupRuntimeConfig} from '../storage/http-cleanup-runtime.ts';
import {readWorkerMachineConfig} from './machine-bindings.ts';

export type WorkerCleanupRuntimeConfig=Omit<HttpCleanupRuntimeConfig,'machine'>;
export function createWorkerHostedCleanupRuntime(
 env:Readonly<Record<string,unknown>>,
 config:WorkerCleanupRuntimeConfig,
 http:typeof fetch=fetch
){
 const fail=():never=>{throw Error('WORKER_CLEANUP_RUNTIME_UNCONFIRMED');};
 if(!config||Object.hasOwn(config,'machine'))return fail();
 try{
  const machine=readWorkerMachineConfig(env,'cleanup');
  if(config.review?.enabled!==true)return createHttpCleanupRuntime(config,http);
  if(!machine)return fail();
  // The cleanup runtime compares its identity and scoped keys with the
  // independently supplied transfer inventory and creates a fresh client
  // for every explicit invocation.
  return createHttpCleanupRuntime({
   review:config.review,mode:config.mode,single:config.single,
   multipart:config.multipart,transferInventory:config.transferInventory,machine
  },http);
 }catch{return fail();}
}
