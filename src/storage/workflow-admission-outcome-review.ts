// Inactive structural review only. No database, authority, transport or permit.
// A matching receipt is NOT authenticated, nor does it prove provider drainage.
import {createHash} from 'node:crypto';
const fail=():never=>{throw Error('ADMISSION_OUTCOME_REVIEW_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const positive=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const keys=Reflect.ownKeys(raw),expected=fields.split(',');
 if(keys.length!==expected.length||expected.some(k=>!Object.hasOwn(raw,k))||keys.some(k=>typeof k!=='string'||!expected.includes(k)))return fail();
 const result:Record<string,unknown>=Object.create(null);
 for(const k of expected){const d=Object.getOwnPropertyDescriptor(raw,k);if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();result[k]=d.value;}
 return result;
}
const requestFields='attemptId,operationId,namespaceDigest,objectId,identityDigest,membershipRevision,actorId,sessionId,transition,requestDigest,expectedJoinedDigest,nextJoinedDigest,namespaceSequence,namespaceEpoch,objectSequence,objectEpoch';
// Input must eventually derive from the locked joined planner and authenticated
// actor/session. This function binds references, not proof of those inputs.
export function prepareAdmissionOutcomeReview(raw:unknown){
 const r=exact(raw,requestFields);
 for(const k of ['attemptId','operationId','objectId','actorId','sessionId'])if(!id(r[k]))return fail();
 for(const k of ['namespaceDigest','identityDigest','requestDigest','expectedJoinedDigest','nextJoinedDigest'])if(!hash(r[k]))return fail();
 if(r.expectedJoinedDigest===r.nextJoinedDigest||!positive(r.membershipRevision)||!positive(r.namespaceSequence)||r.namespaceSequence>4096||!positive(r.objectSequence)||r.objectSequence>4096||
 typeof r.transition!=='string'||!['admit','dispatch','uncertain'].includes(r.transition)||
 ![1,2].includes(r.namespaceEpoch as number)||![1,2].includes(r.objectEpoch as number)||
 (r.transition!=='uncertain'&&(r.namespaceEpoch!==1||r.objectEpoch!==1)))return fail();
 const proposalDigest=sha(['admission-outcome-review-v1',...requestFields.split(',').map(k=>r[k])]);
 return Object.freeze({request:Object.freeze({...r}),proposalDigest,execution:'disabled' as const});
}
type Outcome='not-submitted'|'unknown'|'committed-reference'|'rejected-reference';
// A committed record must bind the exact requested transition and both heads.
// A rejection must be a durable terminal record excluding any later commit of
// this attempt, not a SQL error, missing row, timeout or caller assertion.
function receipt(raw:unknown,attemptId:unknown,proposalDigest:string){
 try{
  const r=exact(raw,'attemptId,proposalDigest,kind,recordId,evidenceDigest');
  if(r.attemptId!==attemptId||r.proposalDigest!==proposalDigest||!id(r.recordId)||!hash(r.evidenceDigest)||
   (r.kind!=='committed'&&r.kind!=='rejected-final'))return null;
  return Object.freeze({kind:r.kind,recordId:r.recordId,evidenceDigest:r.evidenceDigest});
 }catch{return null;}
}
// Replay observations for ONE immutable attempt. The caller must durably record
// submission before I/O in a future integration. This module has no I/O and
// cannot prove the history complete. A retry requires a separately reviewed
// policy; this contract never returns a retry or dispatch instruction.
export type BoundAdmissionReference=Readonly<{request:Readonly<Record<string,unknown>>;proposalDigest:string}>;
// Shared reference replay for domain-specific validated proposals. No authority.
export function reviewBoundAdmissionOutcome(prepared:BoundAdmissionReference,observations:readonly unknown[]){
 if(!id(prepared.request.attemptId)||!hash(prepared.proposalDigest))return fail();
 if(!Array.isArray(observations)||observations.length>128)return fail();
 let status:Outcome='not-submitted',submitted=false,responseSeen=false,reconciled=false,conflict=false;
 let terminal:ReturnType<typeof receipt>=null,observed:ReturnType<typeof receipt>=null;
 for(const raw of observations){
  const e=exact(raw,'kind,proposalDigest,result');
  if(e.proposalDigest!==prepared.proposalDigest)return fail();
  if(e.kind==='submitted'){
   if(submitted||e.result!==null)return fail();submitted=true;status='unknown';continue;
  }
  if(!submitted||(e.kind!=='response'&&e.kind!=='reconciliation'))return fail();
  const r=receipt(e.result,prepared.request.attemptId,prepared.proposalDigest);
  // A delayed initial response may never resolve an ambiguous attempt. After
  // reconciliation begins, only the dedicated lookup lane can resolve it.
  const late=e.kind==='response'&&(responseSeen||reconciled);
  if(e.kind==='response')responseSeen=true;else reconciled=true;
  if(r){
   // Even a late receipt is relevant to conflict detection, but cannot
   // resolve uncertainty. Contradictory positive records are sticky.
   if(observed&&(r.kind!==observed.kind||r.recordId!==observed.recordId||r.evidenceDigest!==observed.evidenceDigest))conflict=true;
   if(!observed)observed=r;
   if(!terminal&&!late)terminal=r;
  }
  if(conflict)status='unknown';
  else if(terminal)status=terminal.kind==='committed'?'committed-reference':'rejected-reference';
  else status='unknown';
 }
 return Object.freeze({proposalDigest:prepared.proposalDigest,status,conflict,execution:'disabled' as const,
  recordId:conflict?null:terminal?.recordId??null,evidenceDigest:conflict?null:terminal?.evidenceDigest??null});
}

export function reviewAdmissionOutcome(rawRequest:unknown,observations:readonly unknown[]){
 return reviewBoundAdmissionOutcome(prepareAdmissionOutcomeReview(rawRequest),observations);
}
