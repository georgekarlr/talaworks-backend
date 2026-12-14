// Inactive cross-contract review. Not an adapter, authority or transport.
// Supplied histories and evidence references are not authenticated.
import {planJoinedWriterAppend,reviewJoinedFencing} from './workflow-joined-fencing-review.ts';
import {fencingReviewHead} from './workflow-writer-fencing-transaction.ts';
import {prepareAdmissionOutcomeReview,reviewAdmissionOutcome} from './workflow-admission-outcome-review.ts';
import {reviewDispatchHandoff} from './workflow-dispatch-handoff-review.ts';
import {writerClosureReference} from './workflow-writer-fencing-evidence.ts';
type JoinedInput=Parameters<typeof reviewJoinedFencing>[0];
type Proposal=Readonly<{before:JoinedInput;expectedJoinedDigest:string;objectId:string;namespaceCommand:unknown;objectCommand:unknown;context:unknown}>;
const fail=():never=>{throw Error('UNIFIED_WRITER_REVIEW_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
// Copy ordinary data before older review functions access it. This boundary
// is for decoded records, not a sandbox for adversarial JS proxies.
function snapshot<T>(raw:T):T{
 let remaining=65536;
 function visit(v:unknown,depth:number):unknown{
  if(--remaining<0||depth>12)return fail();
  if(v===null||typeof v==='boolean')return v;
  if(typeof v==='string')return v.length<=8192?v:fail();
  if(typeof v==='number')return Number.isSafeInteger(v)?v:fail();
  if(!v||typeof v!=='object')return fail();
  const own=Reflect.ownKeys(v),proto=Object.getPrototypeOf(v);
  function data(k:string){
   const d=Object.getOwnPropertyDescriptor(v,k);
   if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();
   return visit(d.value,depth+1);
  }
  if(Array.isArray(v)){
   const len=Object.getOwnPropertyDescriptor(v,'length')?.value;
   if(proto!==Array.prototype||!Number.isSafeInteger(len)||len<0||len>16384||own.length!==len+1)return fail();
   return Object.freeze(Array.from({length:len},(_,i)=>data(String(i))));
  }
  if((proto!==null&&proto!==Object.prototype)||own.length>64||
   own.some(k=>typeof k!=='string'||!/^[a-zA-Z][a-zA-Z0-9]{0,127}$/.test(k)))return fail();
  const out:Record<string,unknown>=Object.create(null);
  for(const k of (own as string[]).sort())out[k]=data(k);
  return Object.freeze(out);
 }
 return visit(raw,0) as T;
}
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const expected=fields.split(','),keys=Object.keys(raw);
 if(keys.length!==expected.length||expected.some(k=>!Object.hasOwn(raw,k)))return fail();
 return raw as Record<string,unknown>;
}
const same=(a:unknown,b:unknown)=>JSON.stringify(snapshot(a))===JSON.stringify(snapshot(b));
function joined(raw:JoinedInput){
 const j=snapshot(raw);
 exact(j,'namespaceDigest,namespaceEvents,members,objects');
 if(!Array.isArray(j.objects))return fail();
 for(const entry of j.objects){
  const i=exact(entry.identity,'scope,scopeKey,physicalKeyDigest,groupId,reservationKind,reservationId,slotId');
  if(!id(i.groupId)||!id(i.reservationId)||!id(i.slotId)||!hash(i.physicalKeyDigest)||
   !['applicant','output','workflow'].includes(String(i.reservationKind)))return fail();
 }
 const head=reviewJoinedFencing(j);
 return {j,head};
}
function build(raw:Proposal){
 const p=snapshot(raw);
 exact(p,'before,expectedJoinedDigest,objectId,namespaceCommand,objectCommand,context');
 const {j:before}=joined(p.before);
 const c=exact(p.context,'attemptId,membershipRevision,actorId,sessionId');
 const entry=before.objects.find(x=>x.identity.scope.objectId===p.objectId);
 if(!entry)return fail();
 const plan=planJoinedWriterAppend(before,p.expectedJoinedDigest,p.objectId,p.namespaceCommand,p.objectCommand);
 const n=plan.namespaceEvent as Record<string,unknown>,o=plan.objectEvent as Record<string,unknown>;
 const prepared=prepareAdmissionOutcomeReview({
  attemptId:c.attemptId,operationId:o.operationId,namespaceDigest:before.namespaceDigest,objectId:p.objectId,
  identityDigest:fencingReviewHead(entry.identity,[]).journalDigest,membershipRevision:c.membershipRevision,
  actorId:c.actorId,sessionId:c.sessionId,transition:o.kind,requestDigest:o.requestDigest,
  expectedJoinedDigest:plan.expectedDigest,nextJoinedDigest:plan.nextDigest,
  namespaceSequence:n.sequence,namespaceEpoch:n.epoch,objectSequence:o.sequence,objectEpoch:o.epoch
 });
 return {before,plan,prepared,objectId:p.objectId};
}
// Derive, rather than accept, the Phase 13 request from the exact Phase 10
// paired append. Actor/session/attempt/revision still require a trusted source.
export function prepareUnifiedWriterAttempt(raw:Proposal){
 const {prepared,plan}=build(raw);
 return Object.freeze({request:prepared.request,proposalDigest:prepared.proposalDigest,
  namespaceEvent:plan.namespaceEvent,objectEvent:plan.objectEvent,execution:'disabled' as const});
}
function inspect(b:ReturnType<typeof build>,rawHistory:readonly unknown[],rawHandoff:unknown){
 const history=snapshot(rawHistory),handoff=snapshot(rawHandoff);
 const admission=reviewAdmissionOutcome(b.prepared.request,history);
 if(handoff===null)return {admission,handoff:null};
 const h=exact(handoff,'metadata,history');
 if(b.prepared.request.transition!=='dispatch'||admission.status!=='committed-reference'||!Array.isArray(h.history))return fail();
 return {admission,handoff:reviewDispatchHandoff(b.prepared.request,history,h.metadata,h.history)};
}
export function reviewUnifiedWriterAttempt(raw:Proposal,observations:readonly unknown[],handoff:unknown=null){
 const b=build(raw),r=inspect(b,observations,handoff);
 return Object.freeze({proposalDigest:b.prepared.proposalDigest,admission:r.admission,handoff:r.handoff,
  status:'review-only' as const,execution:'disabled' as const});
}
function prefix(old:readonly unknown[],later:readonly unknown[]){
 if(old.length>later.length||old.some((e,i)=>!same(e,later[i])))return fail();
}
// Review a single historical dispatch append and its later paired closure.
// Compare all supplied prior member identities and history prefixes; an
// independently supplied snapshot cannot prove global chronological order.
export function reviewUnifiedWriterClosure(raw:Proposal,observations:readonly unknown[],handoff:unknown,later:JoinedInput){
 const b=build(raw),r=inspect(b,observations,handoff),{j:after,head}=joined(later);
 if(b.prepared.request.transition!=='dispatch'||r.admission.status!=='committed-reference'||
  r.handoff?.status!=='outcome-reference'||!hash(r.handoff.outcomeDigest))return fail();
 if(after.namespaceDigest!==b.before.namespaceDigest||after.objects.length!==b.before.objects.length||
  !same([...after.members].sort((a,z)=>a.objectId.localeCompare(z.objectId,'en')),
   [...b.before.members].sort((a,z)=>a.objectId.localeCompare(z.objectId,'en'))))return fail();
 prefix([...b.before.namespaceEvents,b.plan.namespaceEvent],after.namespaceEvents);
 for(const old of b.before.objects){
  const next=after.objects.find(x=>x.identity.scope.objectId===old.identity.scope.objectId);
  if(!next||!same(old.identity,next.identity))return fail();
  prefix(old.identity.scope.objectId===b.objectId?[...old.events,b.plan.objectEvent]:old.events,next.events);
  const laterClosures=new Map(next.closures.map(v=>[(v as Record<string,unknown>).operationId,v]));
  for(const c of old.closures){
   const preserved=laterClosures.get((c as Record<string,unknown>).operationId);
   if(preserved===undefined||!same(c,preserved))return fail();
  }
 }
 const target=after.objects.find(x=>x.identity.scope.objectId===b.objectId);
 if(!target)return fail();
 const operationId=b.prepared.request.operationId;
 const closure=target.closures.find(v=>(v as Record<string,unknown>).operationId===operationId);
 const c=exact(closure,'identityDigest,operationId,requestDigest,role,operationClass,admittedSequence,dispatchSequence,closureSequence,kind,proof');
 if(c.kind!=='conclude'||c.requestDigest!==b.prepared.request.requestDigest||c.identityDigest!==b.prepared.request.identityDigest||
  c.dispatchSequence!==b.prepared.request.objectSequence)return fail();
 // The joined review already binds the namespace closure and all class-
 // specific evidence fields; add exact observed provider outcome linkage.
 const proof=c.proof as Record<string,unknown>;
 if(proof.providerOutcomeDigest!==r.handoff.outcomeDigest)return fail();
 return Object.freeze({status:'references-consistent-only' as const,execution:'disabled' as const,
  proposalDigest:b.prepared.proposalDigest,commitRecordId:r.admission.recordId,handoffDigest:r.handoff.handoffDigest,
  closureDigest:writerClosureReference(c),joinedDigest:head.joinedDigest});
}
