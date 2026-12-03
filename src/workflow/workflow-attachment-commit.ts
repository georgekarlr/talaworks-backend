import {createWorkflowAttachmentReadback,parseWorkflowReservationRequest,parseWorkflowReservationReceipt,parseWorkflowStoredTarget,type WorkflowReadBinding,type WorkflowStoredRepository,type WorkflowStoredTarget} from './workflow-attachment-transfer-contract.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_COMMIT_UNCONFIRMED');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
type Request=ReturnType<typeof parseWorkflowReservationRequest>;
export type WorkflowCommitReceipt={reservationId:string;submissionId:string;attachmentId:string;fieldId:string;bytes:number;mime:WorkflowStoredTarget['mime'];visitRevision:number;stepRevision:number;submissionRevision:number;state:'committed'};
export interface WorkflowCommitRepository extends WorkflowStoredRepository{
 // Fresh authorized read of immutable historical evidence and receipt, even
 // after later revisions/expiry. Null means authoritative absence, not denial.
 lookupCommitted(target:WorkflowStoredTarget):Promise<unknown>;
 // Atomic compare-and-commit: reauthorize actor/session, exact current scope,
 // visible field, unexpired reservation, pinned generation/binding and no
 // cleanup/freeze under lock; persist one immutable receipt and accounting.
 // A concurrent exact replay returns that receipt, never another attachment.
 commitVerified(target:WorkflowStoredTarget):Promise<unknown>;
}
const copy=(t:WorkflowStoredTarget):WorkflowStoredTarget=>({...t,scope:{...t.scope}});
function same(a:WorkflowStoredTarget,b:WorkflowStoredTarget){return JSON.stringify(a)===JSON.stringify(b);}
function context(original:Request,rawReceipt:unknown,rawTarget:unknown){
 const e=parseWorkflowReservationRequest(original),r=parseWorkflowReservationReceipt(rawReceipt,e),target=parseWorkflowStoredTarget(rawTarget,e,r);
 if(r.visitRevision===2147483647||r.submissionRevision===2147483647)return fail();
 function receipt(raw:unknown):WorkflowCommitReceipt{
  const p=obj(raw,'receipt,target'),stored=parseWorkflowStoredTarget(p.target,e,r);
  if(!same(stored,target))return fail();
  const c=obj(p.receipt,'attachmentId,bytes,fieldId,mime,reservationId,state,stepRevision,submissionId,submissionRevision,visitRevision');
  if(!id(c.attachmentId)||c.reservationId!==r.reservationId||c.submissionId!==r.submissionId||c.fieldId!==r.fieldId||c.bytes!==r.bytes||c.mime!==r.mime||c.visitRevision!==r.visitRevision+1||c.stepRevision!==r.stepRevision||c.submissionRevision!==r.submissionRevision+1||c.state!=='committed')return fail();
  return {attachmentId:c.attachmentId,reservationId:r.reservationId,submissionId:r.submissionId,fieldId:r.fieldId,bytes:r.bytes,mime:r.mime,visitRevision:r.visitRevision+1,stepRevision:r.stepRevision,submissionRevision:r.submissionRevision+1,state:'committed'};
 }
 return {e,r,target,receipt};
}
// Private only: original request, receipt and stored target come from server
// state. A target is not proof of readback. Commit always verifies it afresh.
// The factory permits one commit attempt. Explicit recovery is lookup-only;
// never write, delete, release, or retry an ambiguous commit automatically.
export function createWorkflowAttachmentCommit(repo:WorkflowCommitRepository,bindings:readonly WorkflowReadBinding[],now=Date.now){
 const bound=bindings.map(b=>({...b}));
 createWorkflowAttachmentReadback(repo,bound,now);
 let used=false;
 const active=(signal:AbortSignal)=>{if(signal.aborted)return fail();};
 async function lookup(ctx:ReturnType<typeof context>,signal:AbortSignal){
  active(signal);const result=await repo.lookupCommitted(copy(ctx.target));active(signal);
  return result===null?null:ctx.receipt(result);
 }
 return {
  async recover(original:Request,rawReceipt:unknown,rawTarget:unknown,signal:AbortSignal):Promise<WorkflowCommitReceipt|null>{
   try{return await lookup(context(original,rawReceipt,rawTarget),signal);}catch{return fail();}
  },
  async commit(original:Request,rawReceipt:unknown,rawTarget:unknown,signal:AbortSignal):Promise<WorkflowCommitReceipt>{
   if(used)return fail();used=true;
   try{
    const ctx=context(original,rawReceipt,rawTarget),existing=await lookup(ctx,signal);
    if(existing!==null)return existing;
    const live=()=>{active(signal);const t=now();if(!Number.isFinite(t)||t>=ctx.r.expiresAt)return fail();};
    live();
    const reader=createWorkflowAttachmentReadback({async status(s,reservationId){
     const stored=parseWorkflowStoredTarget(await repo.status(s,reservationId),ctx.e,ctx.r);
     if(!same(stored,ctx.target))return fail();return stored;
    }},bound,now);
    const verified=await reader(ctx.e,ctx.r,signal);
    if(!same(verified,ctx.target))return fail();
    live();const result=await repo.commitVerified(copy(ctx.target));
    active(signal);return ctx.receipt(result);
   }catch{return fail();}
  }
 };
}
