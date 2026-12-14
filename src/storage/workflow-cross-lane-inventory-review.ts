// Inactive inventory review. A digest is not authenticated durable state.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {prepareAdmissionOutcomeReview,reviewBoundAdmissionOutcome} from './workflow-admission-outcome-review.ts';
import {prepareNamespaceIssuanceAttempt} from './workflow-namespace-issuance-review.ts';
import {prepareBoundDispatchHandoff,reviewBoundDispatchHandoff} from './workflow-dispatch-handoff-review.ts';
const fail=():never=>{throw Error('CROSS_LANE_INVENTORY_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
type Ref=Readonly<Record<string,unknown>>;
function record(v:unknown):Ref{if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v as Ref;}
function shape(v:unknown,fields:string):v is Ref{
 if(!v||typeof v!=='object'||Array.isArray(v))return false;
 const expected=fields.split(',');return Object.keys(v).length===expected.length&&expected.every(k=>Object.hasOwn(v,k));
}
function exact(v:unknown,fields:string){if(!shape(v,fields))return fail();return v;}
function array(v:unknown,limit:number):readonly unknown[]{if(!Array.isArray(v)||v.length>limit)return fail();return v;}
const digest=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
type Allocation=Readonly<{id:string;kind:string;ownerId:string|null;bindingDigest:string}>;
type Lane='paired'|'namespace';
function rows(paired:unknown,namespace:unknown){
 function lane(raw:unknown,lane:Lane){return array(raw,256).map(v=>{
  const entry=exact(v,'request,observations,handoff');
  const prepared=lane==='paired'?prepareAdmissionOutcomeReview(entry.request):prepareNamespaceIssuanceAttempt(entry.request);
  const attemptId=prepared.request.attemptId;if(!id(attemptId))return fail();
  return {lane,attemptId,entry,prepared};
 });}
 const result=[...lane(paired,'paired'),...lane(namespace,'namespace')];
 result.sort((a,b)=>a.attemptId<b.attemptId?-1:a.attemptId>b.attemptId?1:0);
 if(new Set(result.map(r=>r.attemptId)).size!==result.length)return fail();
 return result;
}
function checkpoint(head:unknown,entries:ReturnType<typeof rows>){
 if(!hash(head))return fail();
 const inventory=entries.map(({lane,attemptId,entry})=>({lane,attemptId,entry}));
 return Object.freeze({attemptCount:entries.length,pairedCount:entries.filter(r=>r.lane==='paired').length,
  namespaceCount:entries.filter(r=>r.lane==='namespace').length,
  digest:createHash('sha256').update(JSON.stringify(['cross-lane-inventory-v1',head,inventory])).digest('hex')});
}
// Reference builder for tests only. A future checkpoint must be independently
// maintained and authenticated. This does not certify a supplied inventory.
export function crossLaneInventoryCheckpoint(head:unknown,paired:unknown,namespace:unknown){
 const data=snapshotChronologyData({head,paired,namespace});return checkpoint(data.head,rows(data.paired,data.namespace));
}
// Reserve all supplied commit IDs, both lanes' attempt IDs, valid bound
// admission receipts (including conflicting/late references), handoff IDs and
// bound provider observation IDs. Only an attempt's own receipt may alias its
// attempt ID; only its own consistent committed receipt may alias a commit.
// Other ID domains (objects, credential nodes, actor/session) are separate.
export function reviewCrossLaneInventory(raw:unknown){
 const input=exact(snapshotChronologyData(raw),'namespaceDigest,membershipRevision,chronologyHead,commits,pairedAttempts,namespaceAttempts,checkpoint');
 if(!hash(input.namespaceDigest)||typeof input.membershipRevision!=='number'||!Number.isSafeInteger(input.membershipRevision)||input.membershipRevision<1)return fail();
 const entries=rows(input.pairedAttempts,input.namespaceAttempts),expected=checkpoint(input.chronologyHead,entries);
 const cp=exact(input.checkpoint,'attemptCount,pairedCount,namespaceCount,digest');
 if(cp.attemptCount!==expected.attemptCount||cp.pairedCount!==expected.pairedCount||cp.namespaceCount!==expected.namespaceCount||cp.digest!==expected.digest)return fail();
 const commits=array(input.commits,512),commitById=new Map<string,Ref>();
 const registry=new Map<string,{kind:string;owner:string}>();
 function reserve(key:unknown,kind:string,owner:string,repeat=false){
  if(!id(key))return fail();const old=registry.get(key);
  if(old){if(!repeat||old.kind!==kind||old.owner!==owner)return fail();return;}
  registry.set(key,{kind,owner});
 }
 for(let i=0;i<commits.length;i++){
  const c=exact(commits[i],'commitId,ordinal,previousDigest,namespaceEvent,objectId,objectEvent');
  if(!id(c.commitId)||c.ordinal!==i+1||commitById.has(c.commitId))return fail();
  commitById.set(c.commitId,c);reserve(c.commitId,'commit',c.commitId);
 }
 const reviewed=entries.map(e=>{
  const r=e.prepared.request;if(r.namespaceDigest!==input.namespaceDigest||r.membershipRevision!==input.membershipRevision)return fail();
  const observations=array(e.entry.observations,128),outcome=reviewBoundAdmissionOutcome(e.prepared,observations);
  if(outcome.status==='not-submitted')return fail();
  const c=commitById.get(e.attemptId);
  if(outcome.status==='committed-reference'){
   if(!c||outcome.recordId!==e.attemptId||outcome.conflict||c.namespaceEvent===null||
    (e.lane==='namespace'?(c.objectEvent!==null||c.objectId!==null):(c.objectEvent===null||c.objectId!==r.objectId)))return fail();
   const n=record(c.namespaceEvent);
   if(n.kind!==r.transition||n.recordId!==r.operationId||n.requestDigest!==r.requestDigest||n.sequence!==r.namespaceSequence||n.epoch!==r.namespaceEpoch)return fail();
  }else{if(c||e.entry.handoff!==null)return fail();reserve(e.attemptId,'attempt',e.attemptId);}
  return {...e,observations,outcome};
 });
 const allocations=new Map<string,Allocation>();
 function allocate(id:string,kind:string,ownerId:string|null,bindingDigest:string){
  const value=Object.freeze({id,kind,ownerId,bindingDigest}),old=allocations.get(id);
  if(old&&JSON.stringify(old)!==JSON.stringify(value))return fail();allocations.set(id,value);
 }
 let receiptReferences=0,handoffs=0,providerReferences=0,committed=0,rejected=0,unknown=0,conflicted=0;
 for(const e of reviewed){
  const {attemptId,prepared,outcome}=e;
  const operation=prepared.request.operationId;if(!id(operation))return fail();
  allocate(attemptId,'attempt-commit',operation,prepared.proposalDigest);
  const receiptIds=new Set<string>(),providerIds=new Set<string>();
  if(outcome.status==='committed-reference')committed++;
  else if(outcome.status==='rejected-reference')rejected++;
  else {unknown++;if(outcome.conflict)conflicted++;}
  for(const rawObservation of e.observations){
   const o=record(rawObservation),r=o.result;
   // Match the positive-reference acceptance rule in shared replay. Invalid
   // or unrelated observations remain unknown, not new registered identities.
   if(!shape(r,'attemptId,proposalDigest,kind,recordId,evidenceDigest')||r.attemptId!==attemptId||r.proposalDigest!==prepared.proposalDigest||
    (r.kind!=='committed'&&r.kind!=='rejected-final')||!id(r.recordId)||!hash(r.evidenceDigest))continue;
   if(r.recordId===attemptId){
    if(commitById.has(attemptId)&&(r.kind!=='committed'||outcome.status!=='committed-reference'))return fail();
   }else {reserve(r.recordId,'receipt',attemptId,true);allocate(r.recordId,'receipt',attemptId,digest(['receipt-identity-v1',prepared.proposalDigest,r.recordId]));}
   receiptIds.add(r.recordId);
  }
  receiptReferences+=receiptIds.size;
  if(e.entry.handoff===null)continue;
  const h=exact(e.entry.handoff,'metadata,history,positions'),metadata=exact(h.metadata,'handoffId,ownerInstanceId,transportDigest');
  const history=array(h.history,128),positions=array(h.positions,128);
  if(!id(metadata.handoffId)||history.length!==positions.length||outcome.status!=='committed-reference')return fail();
  reserve(metadata.handoffId,'handoff',attemptId);handoffs++;
  const bound=prepareBoundDispatchHandoff(prepared,e.observations,metadata);
  reviewBoundDispatchHandoff(prepared,e.observations,metadata,history);
  allocate(metadata.handoffId,'handoff',attemptId,bound.handoffDigest);
  for(const rawEvent of history){
   const event=record(rawEvent),p=event.proof;
   if((event.kind!=='response'&&event.kind!=='reconciliation')||!shape(p,'handoffDigest,recordId,outcomeDigest')||
    p.handoffDigest!==bound.handoffDigest||!id(p.recordId)||!hash(p.outcomeDigest))continue;
   reserve(p.recordId,'provider-outcome',attemptId,true);providerIds.add(p.recordId);
   allocate(p.recordId,'provider-outcome',metadata.handoffId,digest(['provider-outcome-identity-v1',bound.handoffDigest,p.recordId]));
  }
  providerReferences+=providerIds.size;
 }
 return Object.freeze({status:'inventory-references-only' as const,execution:'disabled' as const,checkpoint:expected,
  committed,rejected,unknown,conflicted,handoffs,receiptReferences,providerReferences,allocations:Object.freeze([...allocations.values()])});
}
