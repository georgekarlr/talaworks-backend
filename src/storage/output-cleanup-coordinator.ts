import {createCleanupRepository} from './cleanup-repository.ts';
import {reconcileAttachmentRemoval,type VerifiedRemovalStore} from './attachment-cleanup.ts';
import type {CleanupBinding} from './byos-cleanup-config.ts';
import type {TransferPool} from './transfer-repository.ts';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const fail=():never=>{throw Error('OUTPUT_CLEANUP_UNCONFIRMED');};
// Internal candidate only: no runtime registration, scheduler, CLI, grants,
// environment/config loading or default provider. One explicit reservation per call.
export function createOutputCleanupCoordinator(pool:TransferPool,binding:CleanupBinding,store:VerifiedRemovalStore){
 const pinned=Object.freeze({...binding});
 if(store.destinationId!==pinned.destinationId)return fail();
 const repo=createCleanupRepository(pool,pinned,'output');
 let active=false;
 return async function cleanup(reservationId:string,signal=AbortSignal.timeout(60000)){
  if(typeof reservationId!=='string'||!uuid.test(reservationId)||signal.aborted||active)return fail();
  active=true;
  try{
   return await reconcileAttachmentRemoval(reservationId,repo,id=>id===pinned.destinationId&&store.destinationId===id?store:undefined,signal);
  }catch{return fail();}
  finally{active=false;}
 };
}
