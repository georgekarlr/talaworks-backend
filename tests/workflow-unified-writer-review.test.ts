import test from 'node:test';
import assert from 'node:assert/strict';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';
import {resolveFencingIdentity,fencingReviewHead} from '../src/storage/workflow-writer-fencing-transaction.ts';
import {writerClosureReference} from '../src/storage/workflow-writer-fencing-evidence.ts';
import {reviewJoinedFencing as review} from '../src/storage/workflow-joined-fencing-review.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(x:string)=>x.repeat(64),ns=h('a'),req=h('b'),proof=h('c');
const binding={destinationId:id(2),accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'fixture/'};
const fingerprint=destinationFingerprint('byos',binding);
function identity(n:number){
 const scope={organizationId:id(1),objectId:id(n),destinationId:id(2),mode:'byos' as const,fingerprint};
 return resolveFencingIdentity(scope,{objectId:id(n),reservationKind:'workflow',reservationId:id(n+20),destinationId:id(2),slotId:id(n+40)},
 {organizationId:id(1),groupId:id(3),destinationId:id(2),mode:'byos',fingerprint},binding);
}
const a=identity(10),b=identity(11);
const member=(i:typeof a)=>({objectId:i.scope.objectId,identityDigest:fencingReviewHead(i,[]).journalDigest});
const ne=(sequence:number,kind:string,fields:Record<string,unknown>,epoch=1)=>({namespaceDigest:ns,sequence,epoch,kind,...fields});
const oe=(sequence:number,kind:string,fields:Record<string,unknown>,epoch=1)=>({scopeKey:a.scopeKey,sequence,epoch,kind,...fields});
const root=ne(1,'register-key',{keyRef:id(4),role:'transfer'});
const auth=ne(2,'admit',{recordId:id(5),parentId:id(4),operation:'b2_authorize_account',requestDigest:req,objectId:null,physicalDigest:null,sessionDigest:null});
const step=(sequence:number,kind:string,recordId:string,extra:Record<string,unknown>={},epoch=1)=>ne(sequence,kind,{recordId,requestDigest:req,...extra},epoch);
const bucket=ne(5,'admit',{recordId:id(6),parentId:id(5),operation:'b2_get_upload_url',requestDigest:req,objectId:null,physicalDigest:null,sessionDigest:null});
const initial=[root,auth,step(3,'dispatch',id(5)),step(4,'issued',id(5),{outcomeDigest:proof}),bucket,step(6,'dispatch',id(6)),step(7,'issued',id(6),{outcomeDigest:proof})];
const nAdmit={kind:'admit',recordId:id(7),parentId:id(6),operation:'b2_upload_file',requestDigest:req,objectId:a.scope.objectId,physicalDigest:a.physicalKeyDigest,sessionDigest:null};
const oAdmit={kind:'admit',operationId:id(7),requestDigest:req,role:'d3-workflow',operationClass:'single-upload'};
const nDispatch={kind:'dispatch',recordId:id(7),requestDigest:req};
const oDispatch={kind:'dispatch',operationId:id(7),requestDigest:req};
const nUncertain={...nDispatch,kind:'uncertain'},oUncertain={...oDispatch,kind:'uncertain'};
const empty={namespaceDigest:ns,namespaceEvents:initial,members:[member(a),member(b)],objects:[{identity:a,events:[] as unknown[],closures:[] as unknown[]},{identity:b,events:[] as unknown[],closures:[] as unknown[]}]};
function withEvents(n:readonly unknown[],o:readonly unknown[],closures:readonly unknown[]=[]){
 return {...empty,namespaceEvents:n,objects:[{identity:a,events:o,closures},empty.objects[1]]};
}
const admitted=withEvents([...initial,ne(8,'admit',nAdmit)],[oe(1,'admit',oAdmit)]);
const dispatched=withEvents([...admitted.namespaceEvents,ne(9,'dispatch',nDispatch)],[...admitted.objects[0].events,oe(2,'dispatch',oDispatch)]);
import {prepareUnifiedWriterAttempt as prepare,reviewUnifiedWriterAttempt as inspect,reviewUnifiedWriterClosure as close} from '../src/storage/workflow-unified-writer-review.ts';
import {prepareDispatchHandoffReview} from '../src/storage/workflow-dispatch-handoff-review.ts';
const context={attemptId:id(90),membershipRevision:1,actorId:id(91),sessionId:id(92)};
const proposed={before:admitted,expectedJoinedDigest:review(admitted).joinedDigest,objectId:a.scope.objectId,namespaceCommand:nDispatch,objectCommand:oDispatch,context};
const p=prepare(proposed);
function observations(q:ReturnType<typeof prepare>,kind='committed'){
 return [{kind:'submitted',proposalDigest:q.proposalDigest,result:null},
 {kind:'response',proposalDigest:q.proposalDigest,result:{attemptId:q.request.attemptId,proposalDigest:q.proposalDigest,kind,recordId:id(93),evidenceDigest:proof}}];
}
const obs=observations(p),metadata={handoffId:id(94),ownerInstanceId:id(95),transportDigest:h('f')};
const hd=prepareDispatchHandoffReview(p.request,obs,metadata).handoffDigest;
const event=(sequence:number,kind:string,proof:unknown)=>({handoffDigest:hd,sequence,kind,ownerInstanceId:metadata.ownerInstanceId,proof});
const claim=event(1,'claim',{claimRecordDigest:proof}),marker=event(2,'send-boundary',{sendMarkerDigest:proof});
const result={handoffDigest:hd,recordId:id(96),outcomeDigest:proof};
const handoff={metadata,history:[claim,marker,event(3,'response',result)]};
function closed(outcome=proof){
 const c={identityDigest:member(a).identityDigest,operationId:id(7),requestDigest:req,role:'d3-workflow',operationClass:'single-upload',admittedSequence:1,dispatchSequence:2,closureSequence:3,kind:'conclude',proof:{providerOutcomeDigest:outcome,inflightDrainDigest:proof}};
 return withEvents([...dispatched.namespaceEvents,step(10,'close',id(7),{outcomeDigest:outcome,drainDigest:proof,unusableDigest:null,inventoryDigest:null})],
  [...dispatched.objects[0].events,oe(3,'conclude',{operationId:id(7),requestDigest:req,evidenceDigest:writerClosureReference(c)})],[c]);
}
test('derive exact Phase 13 proposal from both journal heads',()=>{
 assert.equal(p.request.expectedJoinedDigest,review(admitted).joinedDigest);assert.equal(p.request.nextJoinedDigest,review(dispatched).joinedDigest);
 assert.equal(p.request.identityDigest,member(a).identityDigest);assert.equal(p.request.operationId,id(7));assert.equal(p.request.namespaceSequence,9);assert.equal(p.request.objectSequence,2);
 assert.ok(Object.isFrozen(p)&&Object.isFrozen(p.request)&&Object.isFrozen(p.namespaceEvent));assert.equal(p.execution,'disabled');
 assert.throws(()=>prepare({...proposed,expectedJoinedDigest:h('d')}));
 assert.throws(()=>prepare({...proposed,objectCommand:{...oDispatch,operationId:id(99)}}));
});
test('attempt context cannot replace derived operation, heads or actor fields',()=>{
 assert.throws(()=>prepare({...proposed,context:{...context,requestDigest:proof}}));
 const q=prepare({...proposed,context:{...context,actorId:id(99)}});
 assert.notEqual(q.proposalDigest,p.proposalDigest);
 assert.throws(()=>inspect({...proposed,context:{...context,actorId:id(99)}},obs));
});
test('unknown and final rejected attempts cannot acquire a handoff',()=>{
 assert.equal(inspect(proposed,[obs[0]]).admission.status,'unknown');
 assert.equal(inspect(proposed,observations(p,'rejected-final')).admission.status,'rejected-reference');
 assert.throws(()=>inspect(proposed,[obs[0]],handoff));assert.throws(()=>inspect(proposed,observations(p,'rejected-final'),handoff));
 const aInput={...proposed,before:empty,expectedJoinedDigest:review(empty).joinedDigest,namespaceCommand:nAdmit,objectCommand:oAdmit};
 const aProposal=prepare(aInput);assert.equal(aProposal.request.transition,'admit');
 assert.throws(()=>inspect(aInput,observations(aProposal),handoff));
});
test('exact dispatch outcome links to exact paired closure without authorization',()=>{
 const r=inspect(proposed,obs,handoff);assert.equal(r.handoff?.status,'outcome-reference');assert.equal(r.execution,'disabled');
 const c=close(proposed,obs,handoff,closed());assert.equal(c.status,'references-consistent-only');assert.equal(c.execution,'disabled');assert.equal(c.joinedDigest,review(closed()).joinedDigest);
 assert.equal(c.closureDigest,writerClosureReference(closed().objects[0].closures[0]));
 assert.throws(()=>close(proposed,obs,handoff,closed(h('d'))));
});
test('unknown, conflict, and excluded transport do not satisfy conclusion',()=>{
 const later=closed();
 for(const history of [[claim],[claim,marker],[claim,marker,event(3,'response',null),event(4,'response',result)],
  [claim,marker,event(3,'response',result),event(4,'reconciliation',{...result,outcomeDigest:h('d')})],
  [claim,event(2,'exclude-before-send',{ownerRevocationDigest:proof,sendExclusionDigest:proof})]])
  assert.throws(()=>close(proposed,obs,{metadata,history},later));
});
test('reject divergent prefix even if final history is internally valid',()=>{
 const later=closed(),modified={...later,namespaceEvents:later.namespaceEvents.map((v,i)=>i===3?{...(v as Record<string,unknown>),outcomeDigest:h('d')}:v)};
 assert.equal(review(modified).linkedOperations,1);assert.throws(()=>close(proposed,obs,handoff,modified));
 const missing={...later,members:[member(a)],objects:[later.objects[0]]};
 assert.equal(review(missing).linkedOperations,1);assert.throws(()=>close(proposed,obs,handoff,missing));
 assert.throws(()=>close(proposed,obs,handoff,dispatched));
});
test('decoded data boundary denies accessors, ambiguous keys and sparse arrays',()=>{
 const command={...oDispatch};Object.defineProperty(command,'requestDigest',{enumerable:true,get(){throw Error('must not invoke');}});
 assert.throws(()=>prepare({...proposed,objectCommand:command}),/UNIFIED_WRITER_REVIEW_INVALID/);
 assert.throws(()=>prepare({...proposed,objectCommand:{...oDispatch,'a,b':1}}));
 const sparse=Array.from(admitted.namespaceEvents);delete sparse[1];
 assert.throws(()=>prepare({...proposed,before:{...admitted,namespaceEvents:sparse}}),/UNIFIED_WRITER_REVIEW_INVALID/);
 const hidden={...context};Object.defineProperty(hidden,'extra',{value:1});assert.throws(()=>prepare({...proposed,context:hidden}));
});
test('reconciled commit remains held, not a fresh transport claim',()=>{
 const recovery=[obs[0],{kind:'response',proposalDigest:p.proposalDigest,result:null},{...obs[1],kind:'reconciliation'}];
 assert.equal(inspect(proposed,recovery,{metadata,history:[]}).handoff?.status,'recovered-held');
 assert.throws(()=>inspect(proposed,recovery,handoff));
});

test('multipart part-token closure preserves issuance and extra proof requirements',()=>{
 const n=[
  {...root,role:'multipart-transfer'},auth,step(3,'dispatch',id(5)),step(4,'issued',id(5),{outcomeDigest:proof}),
  ne(5,'admit',{recordId:id(7),parentId:id(5),operation:'b2_get_upload_part_url',requestDigest:req,objectId:a.scope.objectId,physicalDigest:a.physicalKeyDigest,sessionDigest:h('e')})
 ];
 const o=[oe(1,'admit',{...oAdmit,operationClass:'upload-token'})],prior=withEvents(n,o);
 const part={...proposed,before:prior,expectedJoinedDigest:review(prior).joinedDigest,context:{...context,attemptId:id(97)}};
 const pp=prepare(part),po=observations(pp),pm={...metadata,handoffId:id(98)},pd=prepareDispatchHandoffReview(pp.request,po,pm).handoffDigest;
 const ph={metadata:pm,history:[claim,marker,event(3,'response',result)].map(e=>({...e,handoffDigest:pd,proof:e.kind==='response'?{...result,handoffDigest:pd}:e.proof}))};
 const c={identityDigest:member(a).identityDigest,operationId:id(7),requestDigest:req,role:'d3-workflow',operationClass:'upload-token',admittedSequence:1,dispatchSequence:2,closureSequence:3,kind:'conclude',proof:{providerOutcomeDigest:proof,inflightDrainDigest:proof,tokenInventoryDigest:proof,tokenUnusableDigest:proof,descendantDrainDigest:proof}};
 const laterN=[...n,step(6,'dispatch',id(7)),step(7,'issued',id(7),{outcomeDigest:proof}),step(8,'close',id(7),{outcomeDigest:proof,drainDigest:proof,unusableDigest:proof,inventoryDigest:proof})];
 const laterO=[...o,oe(2,'dispatch',oDispatch),oe(3,'conclude',{operationId:id(7),requestDigest:req,evidenceDigest:writerClosureReference(c)})];
 assert.equal(close(part,po,ph,withEvents(laterN,laterO,[c])).execution,'disabled');
 const wrong=[...laterN.slice(0,7),{...laterN[7],unusableDigest:h('d')}];
 assert.throws(()=>close(part,po,ph,withEvents(wrong,laterO,[c])));
 const changedSession=laterN.map((v,i)=>i===4?{...v,sessionDigest:h('d')}:v);
 assert.equal(review(withEvents(changedSession,laterO,[c])).linkedOperations,1);
 assert.throws(()=>close(part,po,ph,withEvents(changedSession,laterO,[c])));
});
test('reconciliation reference may match closure but never authorizes execution',()=>{
 const h0={metadata,history:[claim,marker,event(3,'response',null),event(4,'response',result),event(5,'reconciliation',result)]};
 assert.equal(close(proposed,obs,h0,closed()).execution,'disabled');
});
