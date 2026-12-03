import {reconcileAttachmentRemoval,type CleanupRepository,type VerifiedRemovalStore} from './attachment-cleanup.ts';
import type {CleanupBinding} from './byos-cleanup-config.ts';
import {createCleanupRepository} from './cleanup-repository.ts';
import {verifyRemovalDestination,createB2RemovalStore} from './b2-private-store.ts';
import {createRestrictedPool,type RestrictedPool} from './restricted-pool.ts';
import type {DestinationMode} from './destination-manifest.ts';
import {boundCleanupConfig} from './byos-cleanup-config.ts';
// No fallback or batch sweep. A single explicit pending reservation per invocation.
export async function runBoundCleanup(reservationId:string,binding:CleanupBinding,repo:CleanupRepository,store:VerifiedRemovalStore,signal:AbortSignal){
 if(store.destinationId!==binding.destinationId||signal.aborted)throw Error('BYOS_CLEANUP_UNCONFIRMED');
 const bound:CleanupRepository={
  async target(id){
   const t=await repo.target(id);
   if(t.destinationId!==binding.destinationId)throw Error();
   return t;
  },
  async finish(t){
   if(t.destinationId!==binding.destinationId)throw Error();
   await repo.finish(t);
  }
 };
 return reconcileAttachmentRemoval(reservationId,bound,id=>id===binding.destinationId?store:undefined,signal);
}
async function runScopedCleanupOnce(env:Record<string,string|undefined>,reservationId:string,mode:DestinationMode,kind:'applicant'|'output',poolFactory=createRestrictedPool,http:typeof fetch=fetch){
 let pool:RestrictedPool|undefined;
 try{
  if(kind==='output'&&(env.TALAWORKS_STAFF_OUTPUT_CLEANUP_ENABLED!=='true'||env.TALAWORKS_STAFF_OUTPUT_CLEANUP_REVIEWED!=='true'))throw Error();
  const config=boundCleanupConfig(env,mode);
  if(!config||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(reservationId))throw Error();
  pool=poolFactory(config.db);
  const repo=createCleanupRepository(pool,config.binding,kind);
  // First require an authorized pending target. No provider calls for denied work.
  const target=await repo.target(reservationId);
  if(target.destinationId!==config.binding.destinationId)throw Error();
  const signal=AbortSignal.timeout(60000);
  await verifyRemovalDestination(config.store,signal,http);
  const store=createB2RemovalStore(config.store,http);
  return await runBoundCleanup(reservationId,config.binding,repo,store,signal);
 }catch{throw Error('BYOS_CLEANUP_UNCONFIRMED');}
 finally{if(pool)await pool.end().catch(()=>{});}
}

export const runStorageCleanupOnce=(env:Record<string,string|undefined>,reservationId:string,mode:DestinationMode,poolFactory=createRestrictedPool,http:typeof fetch=fetch)=>runScopedCleanupOnce(env,reservationId,mode,'applicant',poolFactory,http);
export const runOutputCleanupOnce=(env:Record<string,string|undefined>,reservationId:string,mode:DestinationMode,poolFactory=createRestrictedPool,http:typeof fetch=fetch)=>runScopedCleanupOnce(env,reservationId,mode,'output',poolFactory,http);

export const runByosCleanupOnce=(env:Record<string,string|undefined>,reservationId:string,poolFactory=createRestrictedPool,http:typeof fetch=fetch)=>runStorageCleanupOnce(env,reservationId,'byos',poolFactory,http);
