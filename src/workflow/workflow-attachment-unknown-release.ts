import {parseWorkflowCleanupUnknownTarget,type WorkflowCleanupUnknownTarget} from './workflow-attachment-cleanup-generation.ts';
import {parseWorkflowUnknownAbsenceMarker} from './workflow-attachment-unknown-absence.ts';
import {parseWorkflowReleaseReceipt,type WorkflowReleaseReceipt} from './workflow-attachment-release.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_UNKNOWN_RELEASE_UNCONFIRMED');};
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
export interface WorkflowUnknownReleaseRepository{
 // Fresh authorized historical reads. Null means authoritative absence,
 // never denial or uncertainty; neither lookup may modify state.
 lookupUnknownReleased(target:WorkflowCleanupUnknownTarget):Promise<unknown>;
 lookupUnknownAbsent(target:WorkflowCleanupUnknownTarget):Promise<unknown>;
 // Future atomic editable-draft transaction: lock exact scope and shared
 // destination; reauthorize, check revisions, durable removal intent,
 // settled single-attempt write fence and exact distinct absence marker.
 // Reject any possible late write, multipart, freeze or accepted evidence.
 // Release one charge, increment visit/unit once, preserve step revision,
 // object allocation and immutable receipt. Exact replay returns same receipt.
 releaseUnknownVerified(target:WorkflowCleanupUnknownTarget):Promise<unknown>;
}
function context(raw:WorkflowCleanupUnknownTarget){
 const target=parseWorkflowCleanupUnknownTarget(raw,raw.scope,raw.reservationId),s=target.scope;
 if(s.visitRevision>=2147483647||s.submissionRevision>=2147483647)return fail();
 function receipt(raw:unknown):WorkflowReleaseReceipt{
  const p=obj(raw,'receipt,target');
  if(JSON.stringify(parseWorkflowCleanupUnknownTarget(p.target,s,target.reservationId))!==JSON.stringify(target))return fail();
  return parseWorkflowReleaseReceipt(p.receipt,target);
 }
 return {target,receipt};
}
// Private candidate; trusted historical target only. No provider operation,
// fabricated generation, fallback to other release reasons or automatic retry.
// Receipt is historical evidence; refresh canonical state after confirmation.
export function createWorkflowUnknownAttachmentRelease(repo:WorkflowUnknownReleaseRepository){
 let used=false;
 function active(signal:AbortSignal){if(signal.aborted)return fail();}
 async function lookup(ctx:ReturnType<typeof context>,signal:AbortSignal){
  active(signal);const raw=await repo.lookupUnknownReleased(ctx.target);active(signal);
  return raw===null?null:ctx.receipt(raw);
 }
 return {
  async recover(raw:WorkflowCleanupUnknownTarget,signal:AbortSignal):Promise<WorkflowReleaseReceipt|null>{
   try{return await lookup(context(raw),signal);}catch{return fail();}
  },
  async release(raw:WorkflowCleanupUnknownTarget,signal:AbortSignal):Promise<WorkflowReleaseReceipt>{
   if(used)return fail();used=true;
   try{
    const ctx=context(raw),existing=await lookup(ctx,signal);if(existing!==null)return existing;
    active(signal);const marker=await repo.lookupUnknownAbsent(ctx.target);active(signal);
    parseWorkflowUnknownAbsenceMarker(marker,ctx.target);
    active(signal);const result=await repo.releaseUnknownVerified(ctx.target);active(signal);
    return ctx.receipt(result);
   }catch{return fail();}
  }
 };
}
