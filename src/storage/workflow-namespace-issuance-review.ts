// Inactive namespace-only attempt review; no raw credentials, I/O or authority.
import {createHash} from 'node:crypto';
import {reviewCredentialLineage} from './workflow-credential-lineage-model.ts';
import {reviewBoundAdmissionOutcome} from './workflow-admission-outcome-review.ts';
import {reviewBoundDispatchHandoff} from './workflow-dispatch-handoff-review.ts';
import {snapshotChronologyData,reviewCommitChronology,chronologyCommitDigest} from './workflow-commit-chronology-review.ts';
const fail=():never=>{throw Error('NAMESPACE_ISSUANCE_REVIEW_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
const positive=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
type Ref=Readonly<Record<string,unknown>>;
function record(v:unknown):Ref{if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v as Ref;}
function exact(v:unknown,fields:string){const r=record(v),keys=fields.split(',');if(Object.keys(r).length!==keys.length||keys.some(k=>!Object.hasOwn(r,k)))return fail();return r;}
function array(v:unknown,limit:number):readonly unknown[]{if(!Array.isArray(v)||v.length>limit)return fail();return v;}
const fields='attemptId,namespaceDigest,membershipRevision,operationId,parentId,keyRef,operation,requestDigest,transition,namespaceSequence,namespaceEpoch,actorId,sessionId,previousCommitDigest,nextCommitDigest';
const transitions=['admit','dispatch','uncertain'];
const issuance=(v:unknown)=>v==='b2_authorize_account'||v==='b2_get_upload_url';
export function prepareNamespaceIssuanceAttempt(raw:unknown){
 const r=exact(snapshotChronologyData(raw),fields);
 for(const k of ['attemptId','operationId','parentId','keyRef','actorId','sessionId'])if(!id(r[k]))return fail();
 for(const k of ['namespaceDigest','requestDigest','previousCommitDigest','nextCommitDigest'])if(!hash(r[k]))return fail();
 if(!issuance(r.operation)||!transitions.includes(String(r.transition))||!positive(r.membershipRevision)||!positive(r.namespaceSequence)||r.namespaceSequence>4096||
 (r.namespaceEpoch!==1&&r.namespaceEpoch!==2)||(r.transition!=='uncertain'&&r.namespaceEpoch!==1)||r.previousCommitDigest===r.nextCommitDigest||
 r.operationId===r.parentId||r.operationId===r.keyRef||(r.operation==='b2_authorize_account'?r.parentId!==r.keyRef:r.parentId===r.keyRef))return fail();
 return Object.freeze({request:r,proposalDigest:sha(['namespace-issuance-attempt-v1',...fields.split(',').map(k=>r[k])]),execution:'disabled' as const});
}
// Reference inventory only. The checkpoint must come from a separate trusted
// source in a future adapter. Rebuilding a truncated history proves nothing.
export function namespaceIssuanceCheckpoint(head:unknown,raw:unknown){
 if(!hash(head))return fail();
 const rows=array(snapshotChronologyData(raw),256).map(v=>{const a=exact(v,'request,observations,handoff'),p=prepareNamespaceIssuanceAttempt(a.request);return {attemptId:String(p.request.attemptId),entry:a};});
 rows.sort((a,b)=>a.attemptId<b.attemptId?-1:a.attemptId>b.attemptId?1:0);
 if(new Set(rows.map(r=>r.attemptId)).size!==rows.length)return fail();
 return Object.freeze({attemptCount:rows.length,digest:sha(['namespace-issuance-inventory-v1',head,rows])});
}
// Compose full namespace lineage with projection chronology and namespace-only
// bindings. Paired writer admission/handoff review remains separate.
export function reviewNamespaceIssuanceBindings(raw:unknown){
 const input=exact(snapshotChronologyData(raw),'chronology,attempts,checkpoint');
 const chronology=reviewCommitChronology(input.chronology),j=record(input.chronology);
 const commits=array(j.commits,512),attempts=array(input.attempts,256);
 const lineage=reviewCredentialLineage(j.namespaceDigest,array(j.namespaceEvents,4096));
 const cp=exact(input.checkpoint,'attemptCount,digest'),expected=namespaceIssuanceCheckpoint(chronology.headDigest,attempts);
 if(cp.attemptCount!==expected.attemptCount||cp.digest!==expected.digest)return fail();
 const ids=new Set<unknown>(),roots=new Set<unknown>(),nodes=new Map<unknown,{root:unknown;parent:unknown;operation:unknown;request:unknown}>();
 const closedParents=new Map<unknown,number>(),stops=new Map<unknown,number>(),required=new Map<unknown,{commit:Ref;event:Ref;node:{root:unknown;parent:unknown;operation:unknown;request:unknown}}>();
 const outcomes=new Map<unknown,{ordinal:number;digest:unknown}[]>();let barrier=Infinity,dispatchCount=0;
 for(const rawCommit of commits){
  const c=record(rawCommit),ordinal=Number(c.ordinal);ids.add(c.commitId);
  if(c.namespaceEvent===null)continue;const e=record(c.namespaceEvent);
  if(e.kind==='register-key'){roots.add(e.keyRef);continue;}
  if(e.kind==='retire-key'){if(!stops.has(e.keyRef))stops.set(e.keyRef,ordinal);continue;}
  if(e.kind==='begin-barrier'){barrier=ordinal;continue;}
  if(e.kind==='admit'){
   const root=roots.has(e.parentId)?e.parentId:nodes.get(e.parentId)?.root;
   if(!id(root)||nodes.has(e.recordId))return fail();
   nodes.set(e.recordId,{root,parent:e.parentId,operation:e.operation,request:e.requestDigest});
  }
  const node=nodes.get(e.recordId);if(!node)return fail();
  if(e.kind==='uncertain'||e.kind==='close'||e.kind==='never-dispatched'){if(!stops.has(e.recordId))stops.set(e.recordId,ordinal);}
  if(e.kind==='close'||e.kind==='never-dispatched')closedParents.set(e.recordId,ordinal);
  if(!issuance(node.operation))continue;
  if(c.objectEvent!==null||c.objectId!==null||node.request!==e.requestDigest)return fail();
  if(transitions.includes(String(e.kind))){required.set(c.commitId,{commit:c,event:e,node});if(e.kind==='dispatch')dispatchCount++;}
  if(e.kind==='issued'||e.kind==='close'){const list=outcomes.get(e.recordId)??[];list.push({ordinal,digest:e.outcomeDigest});outcomes.set(e.recordId,list);}
 }
 const bound=new Set<unknown>(),receiptIds=new Set<unknown>(),handoffIds=new Set<unknown>();
 let committed=0,rejected=0,unknown=0,conflicted=0,heldDispatches=0,linkedOutcomes=0;
 for(const rawAttempt of attempts){
  const a=exact(rawAttempt,'request,observations,handoff'),p=prepareNamespaceIssuanceAttempt(a.request),r=p.request;
  if(r.namespaceDigest!==j.namespaceDigest||r.membershipRevision!==j.membershipRevision)return fail();
  const obs=array(a.observations,128),result=reviewBoundAdmissionOutcome(p,obs);
  if(result.status==='unknown'||result.status==='rejected-reference'){
   if(ids.has(r.attemptId)||a.handoff!==null)return fail();
   if(result.status==='unknown'){unknown++;if(result.conflict)conflicted++;}
   else{if(ids.has(result.recordId)||receiptIds.has(result.recordId))return fail();receiptIds.add(result.recordId);rejected++;}
   continue;
  }
  if(result.status!=='committed-reference'||result.conflict||result.recordId!==r.attemptId||receiptIds.has(result.recordId))return fail();
  const match=required.get(r.attemptId);if(!match)return fail();const {commit:c,event:e,node}=match;
  if(e.recordId!==r.operationId||e.kind!==r.transition||e.sequence!==r.namespaceSequence||e.epoch!==r.namespaceEpoch||node.root!==r.keyRef||node.parent!==r.parentId||node.operation!==r.operation||node.request!==r.requestDigest||c.previousDigest!==r.previousCommitDigest||chronologyCommitDigest(c)!==r.nextCommitDigest)return fail();
  receiptIds.add(result.recordId);bound.add(r.attemptId);committed++;
  if(r.transition!=='dispatch'){if(a.handoff!==null)return fail();continue;}
  const refs=outcomes.get(r.operationId)??[];
  if(a.handoff===null){if(refs.length)return fail();heldDispatches++;continue;}
  const h=exact(a.handoff,'metadata,history,positions'),metadata=exact(h.metadata,'handoffId,ownerInstanceId,transportDigest'),history=array(h.history,128),positions=array(h.positions,128);
  if(!id(metadata.handoffId)||handoffIds.has(metadata.handoffId)||positions.length!==history.length)return fail();handoffIds.add(metadata.handoffId);
  const transport=reviewBoundDispatchHandoff(p,obs,metadata,history);
  const stop=Math.min(barrier,stops.get(r.keyRef)??Infinity,closedParents.get(r.parentId)??Infinity,stops.get(r.operationId)??Infinity);
  let last=Number(c.ordinal),outcomeAt:number|null=null;
  for(let i=0;i<history.length;i++){
   const event=record(history[i]),pos=positions[i];
   if(typeof pos!=='number'||!Number.isSafeInteger(pos)||pos<last||pos>commits.length||((event.kind==='claim'||event.kind==='send-boundary')&&pos>=stop))return fail();last=pos;
   if(transport.status==='outcome-reference'&&outcomeAt===null&&(event.kind==='response'||event.kind==='reconciliation')){
    const prefix=reviewBoundDispatchHandoff(p,obs,metadata,history.slice(0,i+1));
    if(prefix.status==='outcome-reference'&&prefix.outcomeRecordId===transport.outcomeRecordId&&prefix.outcomeDigest===transport.outcomeDigest)outcomeAt=pos;
   }
  }
  if(transport.status==='outcome-reference'){
   if(outcomeAt===null||!hash(transport.outcomeDigest))return fail();
   for(const ref of refs){if(ref.digest!==transport.outcomeDigest||outcomeAt>=ref.ordinal)return fail();linkedOutcomes++;}
  }else{if(refs.length)return fail();heldDispatches++;}
 }
 if(bound.size!==required.size)return fail();
 return Object.freeze({status:'namespace-issuance-references-only' as const,execution:'disabled' as const,chronologyHead:chronology.headDigest,checkpoint:expected,committed,rejected,unknown,conflicted,dispatchCount,heldDispatches,linkedOutcomes,outstandingNamespaceRecords:lineage.outstanding,activeKeys:lineage.activeKeys});
}
