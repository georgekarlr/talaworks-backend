import {parseWorkflowAttachmentScope,type WorkflowAttachmentScope} from './workflow-attachments.ts';
import {parseWorkflowReleaseReceipt,type WorkflowReleaseReceipt} from './workflow-attachment-release.ts';
const fail=():never=>{throw Error('WORKFLOW_ATTACHMENT_NEVER_CLAIMED_UNCONFIRMED');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
export type WorkflowNeverClaimedTarget=Readonly<{scope:Readonly<WorkflowAttachmentScope>;reservationId:string;fieldId:string;cleanupKey:string;destinationId:string;mode:'talaworks_managed'|'byos';fingerprint:string;objectId:string;transferAttemptId:null;generation:null;claimHistory:'never_claimed';state:'removal_pending'}>;
export interface WorkflowNeverClaimedRepository{
 // Fresh authorization for the exact historical target. Null means an
 // authoritative absence of a release receipt, not denial or uncertainty.
 lookupNeverClaimedRelease(target:WorkflowNeverClaimedTarget):Promise<unknown>;
 // Atomically reauthorize editable draft + exact revisions, lock scope and
 // shared destination, match durable removal intent and write fence, and
 // prove NO claim/attempt/session/write authorization EVER existed. Null
 // generation or missing current attempt alone is NOT proof. Refuse unknown
 // outcomes, accepted evidence and frozen visits. Release one charge and
 // advance visit/unit revisions once, retain allocation and historical
 // receipt; exact concurrent replay returns the same immutable receipt.
 releaseNeverClaimed(target:WorkflowNeverClaimedTarget):Promise<unknown>;
}
function parse(raw:unknown):WorkflowNeverClaimedTarget{
 const p=obj(raw,'claimHistory,cleanupKey,destinationId,fieldId,fingerprint,generation,mode,objectId,reservationId,scope,state,transferAttemptId'),scope=parseWorkflowAttachmentScope(p.scope);
 if(!id(p.reservationId)||!id(p.fieldId)||!id(p.cleanupKey)||!id(p.destinationId)||!id(p.objectId)||(p.mode!=='talaworks_managed'&&p.mode!=='byos')||typeof p.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(p.fingerprint)||p.transferAttemptId!==null||p.generation!==null||p.claimHistory!=='never_claimed'||p.state!=='removal_pending'||scope.visitRevision>=2147483647||scope.submissionRevision>=2147483647)return fail();
 return Object.freeze({scope:Object.freeze(scope),reservationId:p.reservationId,fieldId:p.fieldId,cleanupKey:p.cleanupKey,destinationId:p.destinationId,mode:p.mode,fingerprint:p.fingerprint,objectId:p.objectId,transferAttemptId:null,generation:null,claimHistory:'never_claimed',state:'removal_pending'});
}
function receipt(raw:unknown,target:WorkflowNeverClaimedTarget):WorkflowReleaseReceipt{
 const p=obj(raw,'receipt,target');if(JSON.stringify(parse(p.target))!==JSON.stringify(target))return fail();
 return parseWorkflowReleaseReceipt(p.receipt,target);
}
// Private candidate: target is loaded from trusted server-side history, not
// a browser assertion. Only the repository transaction may establish that
// an object could never have been written. No provider or absence-marker
// fallback, no automatic retry and no unknown-generation release path.
export function createWorkflowNeverClaimedRelease(repo:WorkflowNeverClaimedRepository){
 let used=false;
 function active(signal:AbortSignal){if(signal.aborted)return fail();}
 async function lookup(target:WorkflowNeverClaimedTarget,signal:AbortSignal){
  active(signal);const raw=await repo.lookupNeverClaimedRelease(target);active(signal);
  return raw===null?null:receipt(raw,target);
 }
 return {
  async recover(raw:WorkflowNeverClaimedTarget,signal:AbortSignal):Promise<WorkflowReleaseReceipt|null>{
   try{return await lookup(parse(raw),signal);}catch{return fail();}
  },
  async release(raw:WorkflowNeverClaimedTarget,signal:AbortSignal):Promise<WorkflowReleaseReceipt>{
   if(used)return fail();used=true;
   try{
    const target=parse(raw),existing=await lookup(target,signal);if(existing!==null)return existing;
    active(signal);const result=await repo.releaseNeverClaimed(target);active(signal);return receipt(result,target);
   }catch{return fail();}
  }
 };
}
