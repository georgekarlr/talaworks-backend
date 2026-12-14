import test from 'node:test';
import assert from 'node:assert/strict';
import {prepareAdmissionOutcomeReview as prepare,reviewAdmissionOutcome as review} from '../src/storage/workflow-admission-outcome-review.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(c:string)=>c.repeat(64);
const request={attemptId:id(1),operationId:id(2),namespaceDigest:h('a'),objectId:id(3),identityDigest:h('b'),membershipRevision:1,actorId:id(4),sessionId:id(5),transition:'dispatch',requestDigest:h('c'),expectedJoinedDigest:h('d'),nextJoinedDigest:h('e'),namespaceSequence:8,namespaceEpoch:1,objectSequence:2,objectEpoch:1};
const digest=prepare(request).proposalDigest;
const obs=(kind:string,result:unknown=null)=>({kind,proposalDigest:digest,result});
const submitted=obs('submitted');
const committed={attemptId:id(1),proposalDigest:digest,kind:'committed',recordId:id(6),evidenceDigest:h('f')};
const rejected={...committed,kind:'rejected-final',recordId:id(7)};
const check=(history:readonly unknown[],status:string)=>{const r=review(request,history);assert.equal(r.status,status);assert.equal(r.execution,'disabled');return r;};
test('exact immutable proposal binds each field independently',()=>{
 const p=prepare(request);assert.ok(Object.isFrozen(p)&&Object.isFrozen(p.request));assert.equal(p.execution,'disabled');
 assert.equal(prepare(Object.fromEntries(Object.entries(request).reverse())).proposalDigest,digest);
 for(const [key,value] of Object.entries({attemptId:id(9),operationId:id(9),objectId:id(9),actorId:id(9),sessionId:id(9),identityDigest:h('f'),namespaceDigest:h('f'),requestDigest:h('f'),membershipRevision:2,expectedJoinedDigest:h('f'),nextJoinedDigest:h('f'),namespaceSequence:9,objectSequence:3,transition:'uncertain'}))assert.notEqual(prepare({...request,[key]:value}).proposalDigest,digest,key);
});
test('malformed, extra, accessor and invalid transition input denied',()=>{
 for(const value of [{...request,token:'secret'},{...request,transition:'cleanup'},{...request,namespaceEpoch:2},{...request,objectSequence:0},{...request,nextJoinedDigest:request.expectedJoinedDigest},{...request,membershipRevision:NaN}])assert.throws(()=>prepare(value));
 const getter={...request};Object.defineProperty(getter,'attemptId',{enumerable:true,get(){throw Error('must not invoke');}});assert.throws(()=>prepare(getter),/ADMISSION_OUTCOME_REVIEW_INVALID/);
 const extra={...request,[Symbol('extra')]:true};assert.throws(()=>prepare(extra));
 const u=prepare({...request,transition:'uncertain',namespaceEpoch:2,objectEpoch:2});assert.notEqual(u.proposalDigest,digest);
});
test('missing or malformed response never becomes final rejection',()=>{
 check([],'not-submitted');check([submitted],'unknown');
 for(const result of [null,{},'timeout',{kind:'not-found'},{kind:'rejected'},{...committed,attemptId:id(9)},{...committed,proposalDigest:h('a')},{...committed,extra:true}])check([submitted,obs('response',result)],'unknown');
});
test('exact commit and terminal rejection remain reference-only',()=>{
 assert.equal(check([submitted,obs('response',committed)],'committed-reference').recordId,id(6));
 assert.equal(check([submitted,obs('response',rejected)],'rejected-reference').recordId,id(7));
});
test('late response cannot resolve timeout; only exact reconciliation reference',()=>{
 const held=[submitted,obs('response',null),obs('response',committed)];check(held,'unknown');
 check([...held,obs('reconciliation',{kind:'not-found'})],'unknown');
 check([...held,obs('reconciliation',committed)],'committed-reference');
 assert.equal(check([...held,obs('reconciliation',rejected)],'unknown').conflict,true);
 check([submitted,obs('response',null),obs('reconciliation',rejected)],'rejected-reference');
 check([submitted,obs('reconciliation',null),obs('response',committed)],'unknown');
});
test('conflicting terminal records stay unknown even after repeat reconciliation',()=>{
 const initial=[submitted,obs('response',committed)];check([...initial,obs('reconciliation',committed)],'committed-reference');
 const conflict=[...initial,obs('reconciliation',rejected)];assert.equal(check(conflict,'unknown').conflict,true);
 const r=check([...conflict,obs('reconciliation',committed)],'unknown');assert.equal(r.recordId,null);assert.equal(r.evidenceDigest,null);
 assert.equal(check([...initial,obs('reconciliation',{...committed,recordId:id(8)})],'unknown').conflict,true);
});
test('submission cannot repeat or be inferred from receipts',()=>{
 assert.throws(()=>review(request,[submitted,submitted]));assert.throws(()=>review(request,[obs('response',committed)]));
 assert.throws(()=>review(request,[{...submitted,proposalDigest:h('a')}]));
});
test('observation history bounded and no dispatch or retry result',()=>{
 assert.throws(()=>review(request,Array.from({length:129},()=>submitted)));
 const r=check([submitted,obs('response',committed)],'committed-reference');assert.ok(Object.isFrozen(r));
 assert.deepEqual(Object.keys(r).sort(),['conflict','evidenceDigest','execution','proposalDigest','recordId','status']);
});
