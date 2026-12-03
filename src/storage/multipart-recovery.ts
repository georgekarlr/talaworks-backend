import {parsePartIntent,type PartIntent} from './multipart-contract.ts';
import {parseCleanupWork,type CleanupWork} from './multipart-cleanup.ts';
import type {createB2MultipartCleanupStore} from './b2-multipart-cleanup-store.ts';
import {parseMultipartProgress,type MultipartProgress} from './multipart-contract.ts';
const fail=():never=>{throw Error('MULTIPART_RECOVERY_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
export type RecoveryWork={kind:'start'|'part'|'finish'|'none';work:CleanupWork;partAttemptId:string|null;intent:PartIntent|null};
export type ReleaseReceipt={sessionId:string;released:true;bytes:number;revision:number};
export interface MultipartRecoveryRepository{
 target(sessionId:string):Promise<RecoveryWork>;
 record(target:RecoveryWork,providerId:string):Promise<MultipartProgress>;
 release(work:CleanupWork):Promise<ReleaseReceipt>;
}
export function parseRecoveryWork(raw:unknown):RecoveryWork{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='intent,kind,partAttemptId,work')return fail();
 const p=raw as Record<string,unknown>,w=parseCleanupWork(p.work);
 if(w.action!=='recovery_required'||!['start','part','finish','none'].includes(String(p.kind)))return fail();
 const k=p.kind as RecoveryWork['kind'];
 if(k==='part'){
  if(!id(p.partAttemptId)||w.providerId===null)return fail();
  return {kind:k,work:w,partAttemptId:p.partAttemptId,intent:parsePartIntent(p.intent,w.target)};
 }
 if(p.partAttemptId!==null||p.intent!==null||k==='start'&&w.providerId!==null||k==='finish'&&w.providerId===null)return fail();
 return {kind:k,work:w,partAttemptId:null,intent:null};
}
export function parseReleaseReceipt(raw:unknown,w:CleanupWork):ReleaseReceipt{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='bytes,released,revision,sessionId')return fail();
 const p=raw as Record<string,unknown>;
 if(p.sessionId!==w.target.sessionId||p.released!==true||p.bytes!==w.target.bytes||typeof p.revision!=='number'||!Number.isInteger(p.revision)||p.revision<1||p.revision>2147483647)return fail();
 return {sessionId:w.target.sessionId,released:true,bytes:w.target.bytes,revision:p.revision};
}
export function checkRecoveredProgress(raw:unknown,r:RecoveryWork){
 const p=parseMultipartProgress(raw),t=r.work.target;
 if(p.sessionId!==t.sessionId||p.bytes!==t.bytes||p.partBytes!==t.partBytes||p.partCount!==t.partCount||r.kind==='start'&&p.state==='start_pending'||r.kind==='part'&&p.confirmedParts<(r.intent?.partNumber??Infinity)||r.kind==='finish'&&p.state!=='finalize_pending')return fail();
 return p;
}
// Only recover positive evidence. No retry of a provider mutation and no release
// on empty listings. One explicit invocation can record at most one known fact.
export async function recoverMultipartOperation(sessionId:string,repo:MultipartRecoveryRepository,store:ReturnType<typeof createB2MultipartCleanupStore>,signal:AbortSignal){
 try{
  if(!id(sessionId)||signal.aborted)return fail();
  const r=parseRecoveryWork(await repo.target(sessionId)),w=r.work;
  if(w.target.sessionId!==sessionId||w.target.destinationId!==store.destinationId||signal.aborted)return fail();
  if(r.kind==='none')return {status:'no_pending_operation' as const};
  let provider:string;
  if(r.kind==='part'){
   if(!w.providerId||!r.intent||!r.partAttemptId)return fail();
   const p=await store.recoverPart(w.target,w.providerId,r.intent,signal);
   if(p.partNumber!==r.intent.partNumber||p.bytes!==r.intent.bytes||p.sha1!==r.intent.sha1||p.sha256!==r.intent.sha256)return fail();
   provider=w.providerId;
  }else{
   const p=await store.inspect(w.target,w.providerId,signal);
   if(p.state!==(r.kind==='start'?'unfinished':'finished')||!opaque(p.providerId)||w.providerId!==null&&w.providerId!==p.providerId)return fail();
   provider=p.providerId;
  }
  // Positive acknowledged evidence survives a later request abort.
  const progress=checkRecoveredProgress(await repo.record(r,provider),r);
  return {status:'recovered' as const,progress};
 }catch{return fail();}
}
// Separate final capacity transition. The SQL function independently rechecks
// exact durable absence evidence; callers cannot turn a raw observation into a
// release. No provider access is needed, including after a lost commit response.
export async function releaseMultipartCapacity(work:CleanupWork,repo:MultipartRecoveryRepository){
 const w=parseCleanupWork(work);
 if(w.action!=='confirmed'||!w.cleanupKey||!w.cleanupKind||!w.providerId)return fail();
 return parseReleaseReceipt(await repo.release(w),w);
}
