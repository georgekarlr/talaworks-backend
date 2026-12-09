import {createOwnedBodyBoundary,type OwnedBody} from './owned-binary-body.ts';
import {createHash} from 'node:crypto';
import {parseMultipartProgress,parsePartIntent,type MultipartProgress,type PartIntent} from './multipart-contract.ts';
import type {MultipartTarget,MultipartProviderRef,createB2MultipartStore} from './b2-multipart-store.ts';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';

export type MultipartScope={submissionId:string;draftId:string|null;reservationId:string;caseRevision:number;revision:number};
export type MultipartWork={action:'start'|'reconcile_start'|'status'|'write'|'reconcile'|'confirmed'|'finish'|'reconcile_finish'|'finished';progress:MultipartProgress;target:MultipartTarget;transferAttemptId:string;fingerprint:string;mode:'talaworks_managed'|'byos';providerId:string|null;partAttemptId:string|null;intents:PartIntent[];finished:boolean};
export type MultipartEvidence={kind:'start';providerId:string}|{kind:'part';providerId:string;partAttemptId:string;intent:PartIntent}|{kind:'finish';providerId:string};
export interface MultipartRepository{
 begin(scope:MultipartScope):Promise<MultipartWork>;
 status(scope:MultipartScope,sessionId:string):Promise<MultipartWork>;
 claimPart(scope:MultipartScope,sessionId:string,intent:PartIntent):Promise<MultipartWork>;
 beginFinish(scope:MultipartScope,sessionId:string):Promise<MultipartWork>;
 record(work:MultipartWork,evidence:MultipartEvidence):Promise<MultipartProgress>;
}
export type MultipartStore=ReturnType<typeof createB2MultipartStore>;
const fail=():never=>{throw Error('MULTIPART_OUTCOME_UNCONFIRMED');};
const ownedParts=createOwnedBodyBoundary(fail);
export const createMultipartBodyCollector=ownedParts.collector;
// Server-only handoff; handles are consumed exactly once in this domain.
export const consumeOwnedMultipartBody=ownedParts.consume;
export type OwnedMultipartBody=OwnedBody;
export type PartGeometry=Pick<PartIntent,'partNumber'|'offset'|'bytes'>;
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const digest=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const rev=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>=1&&x<=2147483646;
function obj(x:unknown,keys:string):Record<string,unknown>{
 if(!x||typeof x!=='object'||Array.isArray(x)||Object.keys(x).sort().join(',')!==keys)return fail();
 return x as Record<string,unknown>;
}
export function validateMultipartScope(s:MultipartScope):MultipartScope{
 if(!s||!id(s.submissionId)||!id(s.reservationId)||!(s.draftId===null||id(s.draftId))||!rev(s.caseRevision)||!rev(s.revision)||s.draftId===null&&s.caseRevision!==s.revision)return fail();
 return {...s};
}
export function parseMultipartWork(raw:unknown):MultipartWork{
 const p=obj(raw,'action,fingerprint,finished,intents,mode,partAttemptId,progress,providerId,target,transferAttemptId');
 const progress=parseMultipartProgress(p.progress),t=obj(p.target,'bytes,destinationId,expiresAt,objectId,partBytes,partCount,sessionId,sha256');
 if(t.sessionId!==progress.sessionId||t.bytes!==progress.bytes||t.partBytes!==progress.partBytes||t.partCount!==progress.partCount||
 !id(t.objectId)||!id(t.destinationId)||!digest(t.sha256)||typeof t.expiresAt!=='number'||!Number.isSafeInteger(t.expiresAt)||t.expiresAt<1||progress.bytes>MAX_STAGED_BYTES||
 !id(p.transferAttemptId)||!digest(p.fingerprint)||!(p.mode==='talaworks_managed'||p.mode==='byos')||!(p.providerId===null||opaque(p.providerId))||
 !(p.partAttemptId===null||id(p.partAttemptId))||typeof p.finished!=='boolean'||!Array.isArray(p.intents)||typeof p.action!=='string'||
 !['start','reconcile_start','status','write','reconcile','confirmed','finish','reconcile_finish','finished'].includes(p.action))return fail();
 const action=p.action as MultipartWork['action'];
 if((progress.state==='start_pending')!==(p.providerId===null)||p.finished&&progress.state!=='finalize_pending'||
 ['start','reconcile_start'].includes(action)&&progress.state!=='start_pending'||
 ['write','reconcile','confirmed'].includes(action)&&(progress.state!=='uploading'||p.partAttemptId===null)||
 !['write','reconcile','confirmed'].includes(action)&&p.partAttemptId!==null||
 ['write','reconcile'].includes(action)&&progress.pendingPart===null||
 ['finish','reconcile_finish','finished'].includes(action)&&progress.state!=='finalize_pending'||
 action==='finished'&&!p.finished||['finish','reconcile_finish'].includes(action)&&p.finished||
 p.intents.length!==(action==='finish'?progress.partCount:0))return fail();
 const intents=p.intents.map((v,n)=>{const i=parsePartIntent(v,progress);if(i.partNumber!==n+1)return fail();return i;});
 return {action,progress,target:{sessionId:progress.sessionId,objectId:t.objectId,destinationId:t.destinationId,bytes:progress.bytes,partBytes:progress.partBytes,partCount:progress.partCount,sha256:t.sha256,expiresAt:t.expiresAt},transferAttemptId:p.transferAttemptId,fingerprint:p.fingerprint,mode:p.mode,providerId:p.providerId,partAttemptId:p.partAttemptId,intents,finished:p.finished};
}
function sameWork(a:MultipartWork,b:MultipartWork){
 return a.target.sessionId===b.target.sessionId&&a.target.objectId===b.target.objectId&&a.target.destinationId===b.target.destinationId&&a.target.sha256===b.target.sha256&&a.target.expiresAt===b.target.expiresAt&&a.target.bytes===b.target.bytes&&a.target.partBytes===b.target.partBytes&&a.target.partCount===b.target.partCount&&a.transferAttemptId===b.transferAttemptId&&a.fingerprint===b.fingerprint&&a.mode===b.mode&&a.providerId===b.providerId;
}
function validateProgress(raw:unknown,w:MultipartWork,minConfirmed:number){
 const p=parseMultipartProgress(raw);
 if(p.sessionId!==w.target.sessionId||p.bytes!==w.target.bytes||p.partBytes!==w.target.partBytes||p.partCount!==w.target.partCount||p.confirmedParts<minConfirmed)return fail();
 return p;
}
function reference(w:MultipartWork):MultipartProviderRef{
 if(w.providerId===null)return fail();
 return {objectId:w.target.objectId,providerId:w.providerId};
}
// No mutation is attempted until its repository transaction has resolved.
// A rejected commit, provider response or marker is never automatically retried.
export function createMultipartOrchestrator(repo:MultipartRepository,resolve:(id:string)=>MultipartStore|undefined){
 function store(w:MultipartWork){
  const s=resolve(w.target.destinationId);
  if(!s||s.destinationId!==w.target.destinationId)return fail();
  return s;
 }
 function live(signal:AbortSignal){if(signal.aborted)return fail();}
 async function run<T>(work:()=>Promise<T>):Promise<T>{try{return await work();}catch{return fail();}}
 async function uploadSnapshot(scope:MultipartScope,sessionId:string,intent:PartIntent,bytes:Buffer,signal:AbortSignal){
   if(!id(sessionId))return fail();live(signal);
   const before=parseMultipartWork(await repo.status(scope,sessionId));
   if(before.action!=='status'||before.target.sessionId!==sessionId||before.progress.state!=='uploading')return fail();
   const i=parsePartIntent(intent,before.target);
   if(bytes.byteLength!==i.bytes||createHash('sha1').update(bytes).digest('hex')!==i.sha1||createHash('sha256').update(bytes).digest('hex')!==i.sha256)return fail();
   live(signal);
   const w=parseMultipartWork(await repo.claimPart(scope,sessionId,i));
   if(!sameWork(before,w)||w.partAttemptId===null)return fail();
   if(w.action==='confirmed'){
    if(w.progress.confirmedParts<i.partNumber)return fail();
    return w.progress;
   }
   if(!['write','reconcile'].includes(w.action)||w.progress.pendingPart!==i.partNumber||w.progress.confirmedParts!==i.partNumber-1)return fail();
   live(signal);
   const s=store(w),r=reference(w);
   const evidence=w.action==='write'?await s.uploadPart(w.target,r,i,bytes,signal):await s.reconcilePart(w.target,r,i,signal);
   if(evidence.partNumber!==i.partNumber||evidence.bytes!==i.bytes||evidence.sha1!==i.sha1||evidence.sha256!==i.sha256)return fail();
   return validateProgress(await repo.record(w,{kind:'part',providerId:r.providerId,partAttemptId:w.partAttemptId,intent:i}),w,i.partNumber);
 }
 return {
  begin:(input:MultipartScope,signal:AbortSignal)=>run(async()=>{
   const scope=validateMultipartScope(input);live(signal);
   const w=parseMultipartWork(await repo.begin(scope));
   if(w.action==='status')return w.progress;
   if(w.action!=='start'&&w.action!=='reconcile_start')return fail();
   live(signal);
   const s=store(w),r=w.action==='start'?await s.start(w.target,signal):await s.reconcileStart(w.target,signal);
   if(r.objectId!==w.target.objectId||!opaque(r.providerId))return fail();
   // Do not discard an acknowledged provider fact after cancellation.
   const p=validateProgress(await repo.record(w,{kind:'start',providerId:r.providerId}),w,0);
   if(p.state==='start_pending')return fail();
   return p;
  }),
  status:(input:MultipartScope,sessionId:string,signal:AbortSignal)=>run(async()=>{
   const scope=validateMultipartScope(input);if(!id(sessionId))return fail();live(signal);
   const w=parseMultipartWork(await repo.status(scope,sessionId));
   if(w.action!=='status'||w.target.sessionId!==sessionId)return fail();
   return w.progress;
  }),
  uploadPart:(input:MultipartScope,sessionId:string,intent:PartIntent,source:Uint8Array,signal:AbortSignal)=>run(async()=>{
   const scope=validateMultipartScope(input);live(signal);
   if(!(source instanceof Uint8Array)||source.byteLength<1||source.byteLength>MAX_STAGED_BYTES)return fail();
   // Pin mutable input before even the status await.
   return uploadSnapshot(scope,sessionId,{...intent},Buffer.from(source),signal);
  }),
  uploadOwnedPart:(input:MultipartScope,sessionId:string,geometry:PartGeometry,handle:OwnedMultipartBody,signal:AbortSignal)=>run(async()=>{
   const scope=validateMultipartScope(input);live(signal);
   const bytes=ownedParts.consume(handle);
   if(!geometry||Object.keys(geometry).sort().join(',')!=='bytes,offset,partNumber'||geometry.bytes!==bytes.length)return fail();
   const intent={...geometry,sha1:createHash('sha1').update(bytes).digest('hex'),sha256:createHash('sha256').update(bytes).digest('hex')};
   return uploadSnapshot(scope,sessionId,intent,bytes,signal);
  }),
  finish:(input:MultipartScope,sessionId:string,signal:AbortSignal)=>run(async()=>{
   const scope=validateMultipartScope(input);if(!id(sessionId))return fail();live(signal);
   const w=parseMultipartWork(await repo.beginFinish(scope,sessionId));
   if(w.target.sessionId!==sessionId)return fail();
   if(w.action==='finished')return {progress:w.progress,providerFinished:true as const};
   if(w.action!=='finish'&&w.action!=='reconcile_finish')return fail();
   live(signal);
   const s=store(w),r=reference(w);
   const result=w.action==='finish'?await s.finish(w.target,r,w.intents,signal):await s.reconcileFinished(w.target,r,signal);
   if(result.objectId!==w.target.objectId||result.generation!==r.providerId)return fail();
   const p=validateProgress(await repo.record(w,{kind:'finish',providerId:r.providerId}),w,w.target.partCount);
   if(p.state!=='finalize_pending')return fail();
   // Provider finish is NOT attachment commit or release readiness.
   return {progress:p,providerFinished:true as const};
  })
 };
}
