import test from 'node:test';
import assert from 'node:assert/strict';
import {prepareAdmissionOutcomeReview} from '../src/storage/workflow-admission-outcome-review.ts';
import {prepareDispatchHandoffReview as prepare,reviewDispatchHandoff as review} from '../src/storage/workflow-dispatch-handoff-review.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(c:string)=>c.repeat(64);
const request={attemptId:id(1),operationId:id(2),namespaceDigest:h('a'),objectId:id(3),identityDigest:h('b'),membershipRevision:1,actorId:id(4),sessionId:id(5),transition:'dispatch',requestDigest:h('c'),expectedJoinedDigest:h('d'),nextJoinedDigest:h('e'),namespaceSequence:8,namespaceEpoch:1,objectSequence:2,objectEpoch:1};
const proposalDigest=prepareAdmissionOutcomeReview(request).proposalDigest;
const obs=(kind:string,result:unknown=null)=>({kind,proposalDigest,result});
const receipt={attemptId:id(1),proposalDigest,kind:'committed',recordId:id(6),evidenceDigest:h('f')};
const admission=[obs('submitted'),obs('response',receipt)];
const recovered=[obs('submitted'),obs('response',null),obs('reconciliation',receipt)];
const metadata={handoffId:id(7),ownerInstanceId:id(8),transportDigest:h('a')};
const digest=prepare(request,admission,metadata).handoffDigest;
const event=(sequence:number,kind:string,proof:unknown)=>({sequence,kind,proof,handoffDigest:digest,ownerInstanceId:id(8)});
const claim=event(1,'claim',{claimRecordDigest:h('b')});
const send=event(2,'send-boundary',{sendMarkerDigest:h('c')});
const result={handoffDigest:digest,recordId:id(9),outcomeDigest:h('d')};
const check=(history:readonly unknown[],status:string,admissionHistory=admission)=>{const r=review(request,admissionHistory,metadata,history);assert.equal(r.status,status);assert.equal(r.execution,'disabled');return r;};
test('exact immutable handoff binds dispatch commit, owner and transport',()=>{
 const p=prepare(request,admission,metadata);assert.ok(Object.isFrozen(p));assert.equal(p.execution,'disabled');assert.equal(p.initialReference,true);
 for(const [key,value] of Object.entries({handoffId:id(10),ownerInstanceId:id(11),transportDigest:h('f')}))assert.notEqual(prepare(request,admission,{...metadata,[key]:value}).handoffDigest,digest);
 const other=[obs('submitted'),obs('response',{...receipt,recordId:id(10)})];assert.notEqual(prepare(request,other,metadata).handoffDigest,digest);
});
test('uncommitted, rejected, non-dispatch and conflicting admission denied',()=>{
 for(const a of [[],[obs('submitted')],[obs('submitted'),obs('response',{...receipt,kind:'rejected-final'})],[...admission,obs('reconciliation',{...receipt,recordId:id(11)})]])assert.throws(()=>prepare(request,a,metadata));
 const r={...request,transition:'admit'},d=prepareAdmissionOutcomeReview(r).proposalDigest;
 assert.throws(()=>prepare(r,[{kind:'submitted',proposalDigest:d,result:null},{kind:'response',proposalDigest:d,result:{...receipt,proposalDigest:d}}],metadata));
});
test('recovered commit cannot create a fresh claim',()=>{
 check([],'recovered-held',recovered);assert.throws(()=>review(request,recovered,metadata,[claim]));
 const lookupFirst=[obs('submitted'),obs('reconciliation',receipt)];check([],'recovered-held',lookupFirst);assert.throws(()=>review(request,lookupFirst,metadata,[claim]));
 check([],'unclaimed-reference');check([claim],'claimed-unknown');
});
test('claim and send-boundary markers cannot repeat or transfer ownership',()=>{
 check([claim,send],'send-unknown');
 for(const history of [[send],[claim,event(2,'claim',claim.proof)],[claim,send,event(3,'send-boundary',send.proof)],[claim,{...send,ownerInstanceId:id(99)}],[{...claim,sequence:2}],[{...claim,handoffDigest:h('f')}]])assert.throws(()=>review(request,admission,metadata,history));
});
test('positive exclusion before send needs both references; no reopen',()=>{
 const excluded=event(2,'exclude-before-send',{ownerRevocationDigest:h('a'),sendExclusionDigest:h('b')});check([claim,excluded],'excluded-reference');
 for(const history of [[claim,event(2,'exclude-before-send',{ownerRevocationDigest:h('a')})],[claim,send,{...excluded,sequence:3}],[claim,excluded,{...send,sequence:3}],[claim,excluded,event(3,'response',result)]])assert.throws(()=>review(request,admission,metadata,history));
});
test('missing, malformed and late responses hold unknown; reconciliation only',()=>{
 const held=[claim,send,event(3,'response',null),event(4,'response',result)];check(held,'send-unknown');
 check([...held,event(5,'reconciliation',{kind:'not-found'})],'send-unknown');
 assert.equal(check([...held,event(5,'reconciliation',result)],'outcome-reference').outcomeRecordId,id(9));
 check([claim,send,event(3,'reconciliation',null),event(4,'response',result)],'send-unknown');
 check([claim,send,event(3,'response',{...result,handoffDigest:h('f')})],'send-unknown');
});
test('contradictory outcome records remain held including late responses',()=>{
 const direct=[claim,send,event(3,'response',result)];check(direct,'outcome-reference');
 const conflict=[...direct,event(4,'reconciliation',{...result,recordId:id(10)})];assert.equal(check(conflict,'conflict-held').conflict,true);
 assert.equal(check([...conflict,event(5,'reconciliation',result)],'conflict-held').outcomeDigest,null);
 check([claim,send,event(3,'response',null),event(4,'response',result),event(5,'reconciliation',{...result,outcomeDigest:h('f')})],'conflict-held');
});
test('reject extra fields, accessors, unsupported events and unbounded history',()=>{
 const getter={...metadata};Object.defineProperty(getter,'handoffId',{enumerable:true,get(){throw Error('must not invoke');}});
 assert.throws(()=>prepare(request,admission,getter),/DISPATCH_HANDOFF_REVIEW_INVALID/);
 assert.throws(()=>prepare(request,admission,{...metadata,secret:'no'}));assert.throws(()=>review(request,admission,metadata,[{...claim,[Symbol('x')]:true}]));
 assert.throws(()=>review(request,admission,metadata,[claim,event(2,'retry',null)]));assert.throws(()=>review(request,admission,metadata,Array.from({length:129},()=>claim)));
 const r=check([claim,send,event(3,'response',result)],'outcome-reference');assert.ok(Object.isFrozen(r));assert.deepEqual(Object.keys(r).sort(),['conflict','execution','handoffDigest','outcomeDigest','outcomeRecordId','sequence','status']);
});
