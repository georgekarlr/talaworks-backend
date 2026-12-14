// Inactive structural review. No transport, authority, permit or retry API.
import {createHash} from 'node:crypto';
import {prepareAdmissionOutcomeReview,reviewBoundAdmissionOutcome,type BoundAdmissionReference} from './workflow-admission-outcome-review.ts';
const fail=():never=>{throw Error('DISPATCH_HANDOFF_REVIEW_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const keys=Reflect.ownKeys(raw),expected=fields.split(',');
 if(keys.length!==expected.length||keys.some(k=>typeof k!=='string'||!expected.includes(k)))return fail();
 const copy:Record<string,unknown>=Object.create(null);
 for(const k of expected){const d=Object.getOwnPropertyDescriptor(raw,k);if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();copy[k]=d.value;}
 return copy;
}
// All histories must eventually come from authenticated durable records.
// A recovered commit is not a new opportunity to claim transport ownership.
export function prepareBoundDispatchHandoff(p:BoundAdmissionReference,admissionHistory:readonly unknown[],metadata:unknown){
 const r=reviewBoundAdmissionOutcome(p,admissionHistory);
 const m=exact(metadata,'handoffId,ownerInstanceId,transportDigest');
 if(p.request.transition!=='dispatch'||r.status!=='committed-reference'||r.conflict||!id(r.recordId)||!hash(r.evidenceDigest)||
 !id(m.handoffId)||!id(m.ownerInstanceId)||!hash(m.transportDigest))return fail();
 const first=reviewBoundAdmissionOutcome(p,admissionHistory.slice(0,2));
 const initialReference=admissionHistory.length>=2&&exact(admissionHistory[1],'kind,proposalDigest,result').kind==='response'&&first.status==='committed-reference'&&first.recordId===r.recordId&&first.evidenceDigest===r.evidenceDigest;
 const handoffDigest=sha(['dispatch-handoff-review-v1',p.proposalDigest,r.recordId,r.evidenceDigest,m.handoffId,m.ownerInstanceId,m.transportDigest]);
 return Object.freeze({handoffDigest,proposalDigest:p.proposalDigest,commitRecordId:r.recordId,commitEvidenceDigest:r.evidenceDigest,
  handoffId:m.handoffId,ownerInstanceId:m.ownerInstanceId,transportDigest:m.transportDigest,initialReference,execution:'disabled' as const});
}
type Status='unclaimed-reference'|'recovered-held'|'claimed-unknown'|'send-unknown'|'outcome-reference'|'excluded-reference'|'conflict-held';
function observation(raw:unknown,handoffDigest:string){
 try{const r=exact(raw,'handoffDigest,recordId,outcomeDigest');
  if(r.handoffDigest!==handoffDigest||!id(r.recordId)||!hash(r.outcomeDigest))return null;
  return Object.freeze({recordId:r.recordId,outcomeDigest:r.outcomeDigest});
 }catch{return null;}
}
// Claim alone is conservatively outstanding. A send-boundary marker is
// evidence of possible send, not proof that any bytes reached the provider.
// Recovery never returns a new owner, permit or instruction to resend.
export function reviewBoundDispatchHandoff(prepared:BoundAdmissionReference,admissionHistory:readonly unknown[],metadata:unknown,history:readonly unknown[]){
 const p=prepareBoundDispatchHandoff(prepared,admissionHistory,metadata);
 if(!Array.isArray(history)||history.length>128)return fail();
 let sequence=0,claimed=false,sendBoundary=false,excluded=false,responseSeen=false,reconciled=false,conflict=false;
 let observed:ReturnType<typeof observation>=null,terminal:ReturnType<typeof observation>=null;
 for(const raw of history){
  const e=exact(raw,'handoffDigest,sequence,ownerInstanceId,kind,proof');
  if(e.handoffDigest!==p.handoffDigest||e.sequence!==++sequence||e.ownerInstanceId!==p.ownerInstanceId)return fail();
  if(e.kind==='claim'){
   const v=exact(e.proof,'claimRecordDigest');
   if(!p.initialReference||claimed||sequence!==1||!hash(v.claimRecordDigest))return fail();claimed=true;
  }else if(e.kind==='send-boundary'){
   const v=exact(e.proof,'sendMarkerDigest');
   if(!claimed||sendBoundary||excluded||!hash(v.sendMarkerDigest))return fail();sendBoundary=true;
  }else if(e.kind==='exclude-before-send'){
   const v=exact(e.proof,'ownerRevocationDigest,sendExclusionDigest');
   if(!claimed||sendBoundary||excluded||!hash(v.ownerRevocationDigest)||!hash(v.sendExclusionDigest))return fail();excluded=true;
  }else if(e.kind==='response'||e.kind==='reconciliation'){
   if(!sendBoundary||excluded)return fail();
   const v=observation(e.proof,p.handoffDigest),late=e.kind==='response'&&(responseSeen||reconciled);
   if(e.kind==='response')responseSeen=true;else reconciled=true;
   if(v){
    if(observed&&(v.recordId!==observed.recordId||v.outcomeDigest!==observed.outcomeDigest))conflict=true;
    if(!observed)observed=v;
    if(!terminal&&!late)terminal=v;
   }
  }else return fail();
 }
 const status:Status=conflict?'conflict-held':terminal?'outcome-reference':excluded?'excluded-reference':sendBoundary?'send-unknown':claimed?'claimed-unknown':p.initialReference?'unclaimed-reference':'recovered-held';
 // Outcome/exclusion references are not authenticated closure, token
 // unusability, or drainage. Never use this result as a writer permission.
 return Object.freeze({handoffDigest:p.handoffDigest,sequence,status,conflict,execution:'disabled' as const,
  outcomeRecordId:conflict?null:terminal?.recordId??null,outcomeDigest:conflict?null:terminal?.outcomeDigest??null});
}

export function prepareDispatchHandoffReview(request:unknown,admissionHistory:readonly unknown[],metadata:unknown){
 return prepareBoundDispatchHandoff(prepareAdmissionOutcomeReview(request),admissionHistory,metadata);
}
export function reviewDispatchHandoff(request:unknown,admissionHistory:readonly unknown[],metadata:unknown,history:readonly unknown[]){
 return reviewBoundDispatchHandoff(prepareAdmissionOutcomeReview(request),admissionHistory,metadata,history);
}
