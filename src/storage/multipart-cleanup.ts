import {validateMultipartGeometry} from './multipart-contract.ts';
import type {MultipartTarget} from './b2-multipart-store.ts';
import type {createB2MultipartCleanupStore,MultipartCleanupKind} from './b2-multipart-cleanup-store.ts';
import type {DestinationMode} from './destination-manifest.ts';
export type CleanupWork={action:'cancel'|'delete'|'verify_absence'|'confirmed'|'recovery_required';cleanupKey:string|null;cleanupKind:MultipartCleanupKind|null;providerId:string|null;transferAttemptId:string;mode:DestinationMode;fingerprint:string;target:MultipartTarget};
export interface MultipartCleanupRepository{
 begin(sessionId:string):Promise<CleanupWork>;
 recordAbsent(work:CleanupWork):Promise<CleanupWork>;
}
const fail=():never=>{throw Error('MULTIPART_CLEANUP_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
function object(raw:unknown,keys:string){if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();return raw as Record<string,unknown>;}
export function parseCleanupWork(raw:unknown):CleanupWork{
 const w=object(raw,'action,cleanupKey,cleanupKind,fingerprint,mode,providerId,target,transferAttemptId');
 const t=object(w.target,'bytes,destinationId,expiresAt,objectId,partBytes,partCount,sessionId,sha256');
 const g=validateMultipartGeometry({bytes:t.bytes as number,partBytes:t.partBytes as number,partCount:t.partCount as number});
 if(!id(t.sessionId)||!id(t.destinationId)||!id(t.objectId)||!hash(t.sha256)||typeof t.expiresAt!=='number'||!Number.isSafeInteger(t.expiresAt)||t.expiresAt<1||!id(w.transferAttemptId)||!hash(w.fingerprint)||!(w.mode==='byos'||w.mode==='talaworks_managed')||!(w.providerId===null||opaque(w.providerId)))return fail();
 const action=w.action;
 if(action==='recovery_required'){
  if(w.cleanupKey!==null||w.cleanupKind!==null)return fail();
 }else if(action==='cancel'||action==='delete'||action==='verify_absence'||action==='confirmed'){
  if(!id(w.cleanupKey)||w.providerId===null||!(w.cleanupKind==='cancel'||w.cleanupKind==='delete')||(action==='cancel'||action==='delete')&&w.cleanupKind!==action)return fail();
 }else return fail();
 return {action,cleanupKey:w.cleanupKey as string|null,cleanupKind:w.cleanupKind as MultipartCleanupKind|null,providerId:w.providerId,transferAttemptId:w.transferAttemptId,mode:w.mode,fingerprint:w.fingerprint,target:{...g,sessionId:t.sessionId,objectId:t.objectId,destinationId:t.destinationId,sha256:t.sha256,expiresAt:t.expiresAt}};
}
export function sameCleanupWork(a:CleanupWork,b:CleanupWork){
 return a.cleanupKey===b.cleanupKey&&a.cleanupKind===b.cleanupKind&&a.providerId===b.providerId&&a.transferAttemptId===b.transferAttemptId&&a.mode===b.mode&&a.fingerprint===b.fingerprint&&Object.entries(a.target).every(([k,v])=>b.target[k as keyof MultipartTarget]===v);
}
// Internal helper accepts an acknowledged ledger intent, not client evidence.
// The caller must obtain it from the bound repository in the current invocation.
export async function confirmMultipartAbsence(raw:CleanupWork,repo:Pick<MultipartCleanupRepository,'recordAbsent'>,store:ReturnType<typeof createB2MultipartCleanupStore>,signal:AbortSignal):Promise<CleanupWork>{
 const w=parseCleanupWork(raw);
 if(w.target.destinationId!==store.destinationId||signal.aborted||w.action==='recovery_required')return fail();
 if(w.action==='confirmed')return w;
 if(w.providerId===null||w.cleanupKind===null)return fail();
 const outcome=w.action==='verify_absence'?await store.verifyAbsent(w.target,w.providerId,signal):await store.remove(w.target,w.providerId,w.cleanupKind,signal);
 if(outcome!=='verified_absent')return fail();
 // Persist acknowledged absence even if the original request was cancelled.
 const saved=parseCleanupWork(await repo.recordAbsent(w));
 if(saved.action!=='confirmed'||!sameCleanupWork(w,saved))return fail();
 return saved;
}
// No capacity transition here. An unconfirmed removal is never retried
// automatically; a subsequent explicit invocation can only verify absence.
export async function reconcileMultipartCleanup(sessionId:string,repo:MultipartCleanupRepository,store:ReturnType<typeof createB2MultipartCleanupStore>,signal:AbortSignal){
 try{
  if(!id(sessionId)||signal.aborted)return fail();
  const w=parseCleanupWork(await repo.begin(sessionId));
  if(w.target.sessionId!==sessionId||store.destinationId!==w.target.destinationId||signal.aborted)return fail();
  if(w.action==='recovery_required'){
   const observation=await store.inspect(w.target,w.providerId,signal);
   return {status:'recovery_required' as const,observation:observation.state,capacityReleased:false as const};
  }
  await confirmMultipartAbsence(w,repo,store,signal);
  return {status:'verified_absent' as const,capacityReleased:false as const};
 }catch{return fail();}
}
