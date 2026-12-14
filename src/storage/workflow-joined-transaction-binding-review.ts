// Inactive composition. Supplied checkpoints/positions are not authenticated.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewJoinedCommitChronology} from './workflow-joined-commit-chronology-review.ts';
import {prepareUnifiedWriterAttempt} from './workflow-unified-writer-review.ts';
import {prepareAdmissionOutcomeReview,reviewAdmissionOutcome} from './workflow-admission-outcome-review.ts';
import {reviewDispatchHandoff} from './workflow-dispatch-handoff-review.ts';
import {reviewTransactionBindingCore} from './workflow-transaction-binding-core.ts';
type JoinedInput=Parameters<typeof reviewJoinedCommitChronology>[0];
type CoreInput=Parameters<typeof reviewTransactionBindingCore>[0];
type Ref=Readonly<Record<string,unknown>>;
const fail=():never=>{throw Error('JOINED_TRANSACTION_BINDING_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
function record(raw:unknown){if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();return raw as Ref;}
function exact(raw:unknown,fields:string){const r=record(raw),keys=fields.split(',');if(Object.keys(r).length!==keys.length||keys.some(k=>!Object.hasOwn(r,k)))return fail();return r;}
function array(raw:unknown,limit:number):readonly unknown[]{if(!Array.isArray(raw)||raw.length>limit)return fail();return raw;}
function command(event:Ref,metadata:readonly string[]){return Object.fromEntries(Object.entries(event).filter(([k])=>!metadata.includes(k)));}
// Syntactic digest builder for test/reference generation only. The future
// authoritative checkpoint must be separately obtained and authenticated.
export function transactionBindingCheckpoint(chronologyHead:unknown,raw:unknown){
 if(!hash(chronologyHead))return fail();
 const rows=array(snapshotChronologyData(raw),256).map(v=>{
  const a=exact(v,'request,observations,handoff'),p=prepareAdmissionOutcomeReview(a.request);
  if(!id(p.request.attemptId))return fail();return {attemptId:p.request.attemptId,entry:a};
 });
 rows.sort((a,b)=>a.attemptId<b.attemptId?-1:a.attemptId>b.attemptId?1:0);
 if(new Set(rows.map(r=>r.attemptId)).size!==rows.length)return fail();
 return Object.freeze({attemptCount:rows.length,digest:createHash('sha256').update(JSON.stringify(['transaction-binding-checkpoint-v1',chronologyHead,rows])).digest('hex')});
}
export function reviewJoinedTransactionBindings(input:Readonly<{joined:JoinedInput;membershipRevision:number;commits:unknown;checkpoint:unknown;attempts:unknown;bindingCheckpoint:unknown}>){
 const data=snapshotChronologyData(input);
 exact(data,'joined,membershipRevision,commits,checkpoint,attempts,bindingCheckpoint');
 // Prefix derivation replays earlier events. Keep this more expensive
 // composition smaller than the Phase 18 standalone projection core.
 const commits=array(data.commits,512) as unknown as CoreInput['commits'];
 const attempts=array(data.attempts,256);
 const joined=reviewJoinedCommitChronology(data.joined,data.membershipRevision,commits,data.checkpoint);
 const expected=transactionBindingCheckpoint(joined.chronology.headDigest,attempts),cp=exact(data.bindingCheckpoint,'attemptCount,digest');
 if(cp.attemptCount!==expected.attemptCount||cp.digest!==expected.digest)return fail();
 const byId=new Map<unknown,ReturnType<typeof prepareAdmissionOutcomeReview>>();
 const normalized:CoreInput['attempts'][number][]=[];
 for(const row of attempts){
  const a=exact(row,'request,observations,handoff'),p=prepareAdmissionOutcomeReview(a.request),observations=array(a.observations,128);
  const r=reviewAdmissionOutcome(p.request,observations);
  if(byId.has(p.request.attemptId)||r.status==='not-submitted')return fail();byId.set(p.request.attemptId,p);
  let handoff:CoreInput['attempts'][number]['handoff']=null;
  if(a.handoff!==null){
   const h=exact(a.handoff,'metadata,history,positions'),metadata=exact(h.metadata,'handoffId,ownerInstanceId,transportDigest');
   const history=array(h.history,128),positions=array(h.positions,128);
   if(!id(metadata.handoffId)||positions.length!==history.length)return fail();
   const result=reviewDispatchHandoff(p.request,observations,metadata,history);
   const ordered=history.map((raw,i)=>{const e=record(raw),ordinal=positions[i];if(typeof e.kind!=='string'||typeof ordinal!=='number'||!Number.isSafeInteger(ordinal))return fail();return {kind:e.kind,afterCommitOrdinal:ordinal};});
   // Derive the earliest accepted outcome from the validated history, not
   // a separate caller-provided outcome timestamp or status. Late response
   // is never selected as resolution. The prefix replay confirms validity.
   let outcomeAt:number|null=null;
   if(result.status==='outcome-reference'){
    for(let i=0;i<history.length;i++){
     const e=record(history[i]);
     if(e.kind!=='response'&&e.kind!=='reconciliation')continue;
     const prefix=reviewDispatchHandoff(p.request,observations,metadata,history.slice(0,i+1));
     if(prefix.status==='outcome-reference'&&prefix.outcomeRecordId===result.outcomeRecordId&&prefix.outcomeDigest===result.outcomeDigest){outcomeAt=ordered[i].afterCommitOrdinal;break;}
    }
    if(outcomeAt===null)return fail();
   }
   handoff={handoffId:metadata.handoffId,status:result.status,outcomeDigest:result.outcomeDigest,outcomeAt,positions:ordered};
  }
  normalized.push({request:p.request,status:r.status,recordId:r.recordId,conflict:r.conflict,handoff});
 }
 const binding=reviewTransactionBindingCore({namespaceDigest:data.joined.namespaceDigest,membershipRevision:data.membershipRevision,members:data.joined.members,commits,attempts:normalized});
 // Reconstruct exact historical joined prefixes for each paired proposal.
 // All closure records are already checked by full joined replay.
 const ns:unknown[]=[],objects=data.joined.objects.map(x=>({identity:x.identity,events:[] as unknown[],closures:[] as unknown[]}));
 const byObject=new Map(objects.map(x=>[x.identity.scope.objectId,x]));
 const closureByObject=new Map(data.joined.objects.map(x=>[x.identity.scope.objectId,new Map(x.closures.map(c=>[record(c).operationId,c]))]));
 for(const c of commits){
  const n=c.namespaceEvent,o=c.objectEvent,object=c.objectId===null?undefined:byObject.get(c.objectId);
  if(o&&(!object||!c.objectId))return fail();
  if(n&&o&&object&&c.objectId&&['admit','dispatch','uncertain'].includes(String(n.kind))){
   const p=byId.get(c.commitId);if(!p||typeof p.request.expectedJoinedDigest!=='string')return fail();
   const derived=prepareUnifiedWriterAttempt({before:{namespaceDigest:data.joined.namespaceDigest,namespaceEvents:ns,members:data.joined.members,objects},
    expectedJoinedDigest:p.request.expectedJoinedDigest,objectId:c.objectId,
    namespaceCommand:command(n,['namespaceDigest','sequence','epoch']),objectCommand:command(o,['scopeKey','sequence','epoch']),
    context:{attemptId:p.request.attemptId,actorId:p.request.actorId,sessionId:p.request.sessionId,membershipRevision:p.request.membershipRevision}});
   if(derived.proposalDigest!==p.proposalDigest)return fail();
  }
  if(n)ns.push(n);
  if(o&&object&&c.objectId){
   object.events.push(o);
   if(o.kind==='conclude'||o.kind==='never-dispatched'){
    const closure=closureByObject.get(c.objectId)?.get(o.operationId);if(closure===undefined)return fail();object.closures.push(closure);
   }
  }
 }
 return Object.freeze({status:'references-consistent-only' as const,execution:'disabled' as const,joinedDigest:joined.joinedDigest,chronologyHead:joined.chronology.headDigest,bindingCheckpoint:expected,binding});
}
