// Internal composition candidate; not imported by the serving entrypoint.
// The caller supplies only trusted server-side review and destination config.
import {createHttpStorageRuntime,type HttpStorageRuntimeConfig} from '../storage/http-storage-runtime.ts';
import {readWorkerMachineConfig} from './machine-bindings.ts';

export type WorkerTransferRuntimeConfig=Omit<HttpStorageRuntimeConfig,'machine'>;
export function createWorkerHostedTransferRuntime(
 env:Readonly<Record<string,unknown>>,
 config:WorkerTransferRuntimeConfig,
 http:typeof fetch=fetch
){
 const fail=():never=>{throw Error('WORKER_TRANSFER_RUNTIME_UNAVAILABLE');};
 if(!config||Object.hasOwn(config,'machine'))return fail();
 try{
  const machine=readWorkerMachineConfig(env,'transfer');
  if(config.review?.enabled!==true){
   // Disabled composition stays disabled even if credentials are staged.
   return createHttpStorageRuntime(config,http);
  }
  if(!machine)return fail();
  // Explicit projection prevents a caller-supplied machine from overriding
  // bindings. The existing runtime creates fresh clients in forRequest().
  return createHttpStorageRuntime({
   review:config.review,managed:config.managed,byos:config.byos,machine
  },http);
 }catch{return fail();}
}
