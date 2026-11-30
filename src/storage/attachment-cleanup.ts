// Internal cleanup coordination contract. No live deletion adapter is provided.
export type CleanupTarget={reservationId:string;cleanupKey:string;destinationId:string;objectId:string;generation:string};
export interface CleanupRepository {
 target(reservationId:string):Promise<CleanupTarget>;
 finish(target:CleanupTarget):Promise<void>;
}
export interface VerifiedRemovalStore {
 readonly destinationId:string;
 // Must authenticate exact bucket/prefix/generation and independently prove no
 // remaining physical object for this reservation. A generic 404 or timeout is unknown.
 removeAndVerifyAbsent(target:CleanupTarget,signal:AbortSignal):Promise<'verified_absent'|'unknown'>;
}
export async function reconcileAttachmentRemoval(reservationId:string,repo:CleanupRepository,resolve:(destinationId:string)=>VerifiedRemovalStore|undefined,signal=AbortSignal.timeout(30000)){
 try{
  if(signal.aborted)throw Error();
  const t=await repo.target(reservationId);
  if(t.reservationId!==reservationId||!t.cleanupKey||!t.objectId||!t.generation||signal.aborted)throw Error();
  const store=resolve(t.destinationId);
  if(!store||store.destinationId!==t.destinationId)throw Error();
  if(await store.removeAndVerifyAbsent(t,signal)!=='verified_absent'||signal.aborted)throw Error();
  await repo.finish(t);
  return {status:'released' as const};
 }catch{throw new Error('ATTACHMENT_CLEANUP_UNCONFIRMED');}
}
