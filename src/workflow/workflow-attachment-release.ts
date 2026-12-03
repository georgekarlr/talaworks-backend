import {parseWorkflowAbsenceTarget,parseWorkflowAbsenceMarker,type WorkflowAbsenceTarget} from './workflow-attachment-absence.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_RELEASE_UNCONFIRMED');};
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
export type WorkflowReleaseReceipt=Readonly<{reservationId:string;submissionId:string;fieldId:string;visitRevision:number;stepRevision:number;submissionRevision:number;state:'released'}>;
export interface WorkflowReleaseRepository{
 // Freshly authorized lookup of historical evidence; null means authoritative
 // absence, never denial or uncertainty. Lookup does not modify state.
 lookupVerifiedAbsent(target:WorkflowAbsenceTarget):Promise<unknown>;
 lookupReleased(target:WorkflowAbsenceTarget):Promise<unknown>;
 // Future editable-draft-only transaction: reauthorize exact scope, lock the
 // shared destination, match durable intent and immutable absence marker,
 // deny new writes, freeze or accepted evidence, release one charge and
 // advance visit/unit revisions once, keeping step revision unchanged.
 // Exact concurrent replay returns the existing immutable receipt. Keep the
 // global object allocation forever subject to separate retention review.
 releaseVerified(target:WorkflowAbsenceTarget):Promise<unknown>;
}
// Shared minimal receipt parser. Callers must first validate the entire
// historical target envelope; these fields alone do not prove release.
export function parseWorkflowReleaseReceipt(raw:unknown,target:Pick<WorkflowAbsenceTarget,'scope'|'reservationId'|'fieldId'>):WorkflowReleaseReceipt{
 const s=target.scope;
 if(s.visitRevision>=2147483647||s.submissionRevision>=2147483647)return fail();
 const r=obj(raw,'fieldId,reservationId,state,stepRevision,submissionId,submissionRevision,visitRevision');
 if(r.reservationId!==target.reservationId||r.fieldId!==target.fieldId||r.submissionId!==s.submissionId||r.visitRevision!==s.visitRevision+1||r.stepRevision!==s.stepRevision||r.submissionRevision!==s.submissionRevision+1||r.state!=='released')return fail();
 return Object.freeze({reservationId:target.reservationId,submissionId:s.submissionId,fieldId:target.fieldId,visitRevision:s.visitRevision+1,stepRevision:s.stepRevision,submissionRevision:s.submissionRevision+1,state:'released'});
}
function context(raw:WorkflowAbsenceTarget){
 const target=parseWorkflowAbsenceTarget(raw,raw.scope,raw.reservationId),s=target.scope;
 if(s.visitRevision>=2147483647||s.submissionRevision>=2147483647)return fail();
 function receipt(raw:unknown):WorkflowReleaseReceipt{
  const p=obj(raw,'receipt,target'),actual=parseWorkflowAbsenceTarget(p.target,s,target.reservationId);
  if(JSON.stringify(actual)!==JSON.stringify(target))return fail();
  return parseWorkflowReleaseReceipt(p.receipt,target);
 }
 return {target,receipt};
}
// Private candidate: trusted historical target from server state, not browser
// proof. No provider access or deletion. A returned receipt is historical;
// refresh canonical state before using any readiness or capacity information.
// Frozen-visit erasure and unknown-generation cleanup are separate designs.
export function createWorkflowAttachmentRelease(repo:WorkflowReleaseRepository){
 let used=false;
 function active(signal:AbortSignal){if(signal.aborted)return fail();}
 async function lookup(ctx:ReturnType<typeof context>,signal:AbortSignal){
  active(signal);const raw=await repo.lookupReleased(ctx.target);active(signal);
  return raw===null?null:ctx.receipt(raw);
 }
 return {
  async recover(raw:WorkflowAbsenceTarget,signal:AbortSignal):Promise<WorkflowReleaseReceipt|null>{
   try{return await lookup(context(raw),signal);}catch{return fail();}
  },
  async release(raw:WorkflowAbsenceTarget,signal:AbortSignal):Promise<WorkflowReleaseReceipt>{
   if(used)return fail();used=true;
   try{
    const ctx=context(raw),existing=await lookup(ctx,signal);
    if(existing!==null)return existing;
    active(signal);const marker=await repo.lookupVerifiedAbsent(ctx.target);active(signal);
    parseWorkflowAbsenceMarker(marker,ctx.target);
    active(signal);const result=await repo.releaseVerified(ctx.target);active(signal);
    return ctx.receipt(result);
   }catch{return fail();}
  }
 };
}
