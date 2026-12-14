import test from 'node:test';
import assert from 'node:assert/strict';
import {prepareAdmissionOutcomeReview} from '../src/storage/workflow-admission-outcome-review.ts';
import {prepareNamespaceIssuanceAttempt} from '../src/storage/workflow-namespace-issuance-review.ts';
import {prepareBoundDispatchHandoff} from '../src/storage/workflow-dispatch-handoff-review.ts';
import {crossLaneInventoryCheckpoint as checkpoint,reviewCrossLaneInventory as review} from '../src/storage/workflow-cross-lane-inventory-review.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(x:string)=>x.repeat(64),ns=h('a'),req=h('b'),proof=h('c'),head=h('d');
const base={namespaceDigest:ns,membershipRevision:1,actorId:id(90),sessionId:id(91),requestDigest:req,transition:'dispatch',namespaceEpoch:1};
const paired={...base,attemptId:id(101),operationId:id(10),objectId:id(20),identityDigest:h('e'),expectedJoinedDigest:h('a'),nextJoinedDigest:h('b'),namespaceSequence:1,objectSequence:1,objectEpoch:1};
const namespace={...base,attemptId:id(102),operationId:id(11),parentId:id(1),keyRef:id(1),operation:'b2_authorize_account',namespaceSequence:2,previousCommitDigest:h('e'),nextCommitDigest:h('f')};
const commits=[{commitId:id(101),ordinal:1,previousDigest:h('e'),namespaceEvent:{kind:'dispatch',recordId:paired.operationId,requestDigest:req,sequence:1,epoch:1},objectId:paired.objectId,objectEvent:{kind:'dispatch',operationId:paired.operationId}},
 {commitId:id(102),ordinal:2,previousDigest:h('f'),namespaceEvent:{kind:'dispatch',recordId:namespace.operationId,requestDigest:req,sequence:2,epoch:1},objectId:null,objectEvent:null}];
type Request=typeof paired|typeof namespace;
function entry(request:Request,kind:'committed'|'rejected-final'|'unknown',recordId=request.attemptId,handoffId:string|null=null,outcomeId=id(400)){
 const p='objectId' in request?prepareAdmissionOutcomeReview(request):prepareNamespaceIssuanceAttempt(request);
 const submitted={kind:'submitted',proposalDigest:p.proposalDigest,result:null};
 const observations=kind==='unknown'?[submitted]:[submitted,{kind:'response',proposalDigest:p.proposalDigest,result:{attemptId:request.attemptId,proposalDigest:p.proposalDigest,kind,recordId,evidenceDigest:proof}}];
 if(handoffId===null)return {request,observations,handoff:null};
 const metadata={handoffId,ownerInstanceId:id(501),transportDigest:h('f')};
 const hd=prepareBoundDispatchHandoff(p,observations,metadata).handoffDigest;
 const e=(sequence:number,kind:string,proof:unknown)=>({handoffDigest:hd,ownerInstanceId:metadata.ownerInstanceId,sequence,kind,proof});
 return {request,observations,handoff:{metadata,positions:[2,2,2],history:[e(1,'claim',{claimRecordDigest:proof}),e(2,'send-boundary',{sendMarkerDigest:proof}),e(3,'response',{handoffDigest:hd,recordId:outcomeId,outcomeDigest:proof})]}};
}
const a=entry(paired,'committed',paired.attemptId,id(201),id(301)),b=entry(namespace,'committed',namespace.attemptId,id(202),id(302));
const u=entry({...paired,attemptId:id(110)},'unknown'),r=entry({...namespace,attemptId:id(111)},'rejected-final',id(112));
const pRows=[a,u],nRows=[b,r];
function fixture(pairedAttempts:readonly unknown[]=pRows,namespaceAttempts:readonly unknown[]=nRows){return {namespaceDigest:ns,membershipRevision:1,chronologyHead:head,commits,pairedAttempts,namespaceAttempts,checkpoint:checkpoint(head,pairedAttempts,namespaceAttempts)};}
test('combined inventory retains both committed lanes and unresolved/rejected submissions',()=>{
 const result=review(fixture());assert.deepEqual([result.committed,result.unknown,result.rejected,result.handoffs,result.receiptReferences,result.providerReferences],[2,1,1,2,3,2]);assert.equal(result.execution,'disabled');assert.ok(Object.isFrozen(result));
 assert.equal(review(fixture([...pRows].reverse(),[...nRows].reverse())).checkpoint.digest,result.checkpoint.digest);
});
test('omitting unresolved inventory or changing chronology head invalidates checkpoint',()=>{
 const f=fixture();assert.throws(()=>review({...f,pairedAttempts:[a]}));assert.throws(()=>review({...f,namespaceAttempts:[b]}));assert.throws(()=>review({...f,chronologyHead:h('f')}));
 assert.throws(()=>review({...f,membershipRevision:2}));
});
test('duplicate cross-lane attempt ID and unknown attempt claiming a commit denied',()=>{
 assert.throws(()=>fixture(pRows,[...nRows,entry({...namespace,attemptId:u.request.attemptId},'unknown')]));
 assert.throws(()=>review(fixture([entry({...paired,attemptId:namespace.attemptId},'unknown')],[r])));
});
test('receipt collisions with other lane receipt, attempt or commit denied',()=>{
 for(const recordId of [r.observations[1].result!.recordId,r.request.attemptId,b.request.attemptId]){
  const e=entry({...paired,attemptId:id(115)},'rejected-final',String(recordId));assert.throws(()=>review(fixture([...pRows,e],nRows)));
 }
 assert.equal(review(fixture(pRows,[b,entry({...namespace,attemptId:id(111)},'rejected-final')])).rejected,1);
});
test('late and conflicting positive receipt references remain registered',()=>{
 const e=entry({...paired,attemptId:id(116)},'rejected-final',id(117)),late={...e.observations[1],kind:'reconciliation',result:{...e.observations[1].result!,kind:'committed',recordId:id(118)}};
 const conflict={...e,observations:[...e.observations,late]};assert.equal(review(fixture([...pRows,conflict],nRows)).conflicted,1);
 const other=entry({...namespace,attemptId:id(119)},'rejected-final',id(118));assert.throws(()=>review(fixture([...pRows,conflict],[...nRows,other])));
});
test('cross-lane duplicate handoff and provider outcome ID denied',()=>{
 assert.throws(()=>review(fixture(pRows,[entry(namespace,'committed',namespace.attemptId,id(201),id(302)),r])));
 assert.throws(()=>review(fixture(pRows,[entry(namespace,'committed',namespace.attemptId,id(202),id(301)),r])));
 assert.throws(()=>review(fixture(pRows,[entry(namespace,'committed',namespace.attemptId,id(202),id(112)),r])));
});
test('valid repeat provider references on same handoff are counted once',()=>{
 const h0=b.handoff!;const repeated={...b,handoff:{...h0,positions:[2,2,2,2],history:[...h0.history,{...h0.history[2],sequence:4,kind:'reconciliation'}]}};
 assert.equal(review(fixture(pRows,[repeated,r])).providerReferences,2);
});
test('replayed lane shape and commit transition cannot be substituted',()=>{
 const f=fixture();assert.throws(()=>review({...f,commits:[{...commits[0],objectEvent:null,objectId:null},commits[1]]}));assert.throws(()=>review({...f,commits:[{...commits[0],namespaceEvent:{...commits[0].namespaceEvent,sequence:3}},commits[1]]}));
 const bad={...f};Object.defineProperty(bad,'pairedAttempts',{enumerable:true,get(){throw Error('getter');}});assert.throws(()=>review(bad),/COMMIT_CHRONOLOGY_INVALID/);
});
