import test from 'node:test';
import assert from 'node:assert/strict';
import {reviewTransactionBindingCore as review} from '../src/storage/workflow-transaction-binding-core.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(x:string)=>x.repeat(64),ns=h('a'),req=h('b'),identity=h('c'),proof=h('d');
const n=(sequence:number,kind:string,fields:Record<string,unknown>)=>({sequence,epoch:1,kind,...fields});
const commits=[
 {commitId:id(101),ordinal:1,objectId:null,namespaceEvent:n(1,'register-key',{keyRef:id(1)}),objectEvent:null},
 {commitId:id(102),ordinal:2,objectId:null,namespaceEvent:n(2,'admit',{recordId:id(2),parentId:id(1)}),objectEvent:null},
 {commitId:id(103),ordinal:3,objectId:null,namespaceEvent:n(3,'dispatch',{recordId:id(2)}),objectEvent:null},
 {commitId:id(104),ordinal:4,objectId:id(9),namespaceEvent:n(4,'admit',{recordId:id(3),parentId:id(2),requestDigest:req}),objectEvent:n(1,'admit',{operationId:id(3),requestDigest:req})},
 {commitId:id(105),ordinal:5,objectId:id(9),namespaceEvent:n(5,'dispatch',{recordId:id(3),requestDigest:req}),objectEvent:n(2,'dispatch',{operationId:id(3),requestDigest:req})},
 {commitId:id(106),ordinal:6,objectId:null,namespaceEvent:n(6,'retire-key',{keyRef:id(1)}),objectEvent:null},
 {commitId:id(107),ordinal:7,objectId:id(9),namespaceEvent:n(7,'close',{recordId:id(3),outcomeDigest:proof}),objectEvent:n(3,'conclude',{operationId:id(3)})}
];
const request=(attempt:number,transition:string,nsseq:number,oseq:number)=>({attemptId:id(attempt),operationId:id(3),namespaceDigest:ns,objectId:id(9),identityDigest:identity,membershipRevision:1,transition,requestDigest:req,namespaceSequence:nsseq,namespaceEpoch:1,objectSequence:oseq,objectEpoch:1});
const admit={request:request(104,'admit',4,1),status:'committed-reference',recordId:id(104),conflict:false,handoff:null};
const handoff={handoffId:id(40),status:'outcome-reference',outcomeDigest:proof,outcomeAt:6,positions:[{kind:'claim',afterCommitOrdinal:5},{kind:'send-boundary',afterCommitOrdinal:5},{kind:'response',afterCommitOrdinal:6}]};
const dispatch={request:request(105,'dispatch',5,2),status:'committed-reference',recordId:id(105),conflict:false,handoff};
const unknown={request:request(120,'dispatch',5,2),status:'unknown',recordId:null,conflict:false,handoff:null};
const rejected={...unknown,request:request(121,'dispatch',5,2),status:'rejected-reference',recordId:id(122)};
const fixture={namespaceDigest:ns,membershipRevision:1,members:[{objectId:id(9),identityDigest:identity}],commits,attempts:[admit,dispatch,unknown,rejected]};
test('all paired commits bound and unresolved attempts retained',()=>{const r=review(fixture);assert.deepEqual([r.committed,r.unknown,r.rejected,r.linkedOutcomes,r.namespaceDispatches],[2,1,1,1,1]);assert.equal(r.execution,'disabled');assert.ok(Object.isFrozen(r));});
test('missing, duplicate and wrong commit bindings denied',()=>{assert.throws(()=>review({...fixture,attempts:[admit]}));assert.throws(()=>review({...fixture,attempts:[admit,dispatch,dispatch]}));assert.throws(()=>review({...fixture,attempts:[admit,{...dispatch,recordId:id(104)}]}));});
test('exact namespace identity, revision, request, sequence and epoch required',()=>{for(const patch of [{objectId:id(8)},{namespaceDigest:h('f')},{membershipRevision:2},{identityDigest:h('e')},{requestDigest:h('f')},{namespaceSequence:4},{objectEpoch:2},{transition:'uncertain'}])assert.throws(()=>review({...fixture,attempts:[admit,{...dispatch,request:{...dispatch.request,...patch}}]}));});
test('unknown or rejected attempt cannot coexist with same commit ID or handoff',()=>{assert.throws(()=>review({...fixture,attempts:[admit,{...unknown,request:dispatch.request}]}));assert.throws(()=>review({...fixture,attempts:[admit,dispatch,{...unknown,handoff}]}));assert.throws(()=>review({...fixture,attempts:[admit,dispatch,{...rejected,recordId:id(105)}]}));});
test('missing transport is held when open, but cannot explain a closure',()=>{assert.throws(()=>review({...fixture,attempts:[admit,{...dispatch,handoff:null}]}));const r=review({...fixture,commits:commits.slice(0,-1),attempts:[admit,{...dispatch,handoff:null}]});assert.equal(r.heldDispatches,1);});
test('marker after retirement or barrier denied, late outcome remains observable',()=>{for(const kind of ['retire-key','begin-barrier']){const c=commits.map((v,i)=>i===5?{...v,namespaceEvent:n(6,kind,{keyRef:id(1)})}:v);assert.throws(()=>review({...fixture,commits:c,attempts:[admit,{...dispatch,handoff:{...handoff,positions:[handoff.positions[0],{kind:'send-boundary',afterCommitOrdinal:6},handoff.positions[2]]}}]}));}assert.equal(review(fixture).linkedOutcomes,1);});
test('closure cannot precede matching observation or accept conflict/exclusion',()=>{for(const patch of [{outcomeDigest:h('e')},{outcomeAt:7,positions:[...handoff.positions.slice(0,2),{kind:'response',afterCommitOrdinal:7}]},{status:'conflict-held',outcomeAt:null,outcomeDigest:null},{status:'excluded-reference',outcomeAt:null,outcomeDigest:null}])assert.throws(()=>review({...fixture,attempts:[admit,{...dispatch,handoff:{...handoff,...patch}}]}));});
test('part-token issuance and closure must both match preceding outcome reference',()=>{const c=[...commits.slice(0,6),{commitId:id(108),ordinal:7,objectId:null,namespaceEvent:n(7,'issued',{recordId:id(3),outcomeDigest:proof}),objectEvent:null},{...commits[6],ordinal:8}];assert.equal(review({...fixture,commits:c}).linkedOutcomes,2);assert.throws(()=>review({...fixture,commits:c.map((v,i)=>i===6?{...v,namespaceEvent:{...v.namespaceEvent,outcomeDigest:h('e')}}:v)}));});
test('ancestor terminal stops marker while earlier uncertainty does not permanently stop descendant',()=>{
 const ancestor=(kind:string)=>commits.map((c,i)=>i===5?{...c,namespaceEvent:n(6,kind,{recordId:id(2)})}:c);
 const late={...dispatch,handoff:{...handoff,positions:[handoff.positions[0],{kind:'send-boundary',afterCommitOrdinal:6},handoff.positions[2]]}};
 for(const kind of ['close','never-dispatched'])assert.throws(()=>review({...fixture,commits:ancestor(kind),attempts:[admit,late]}));
 // Normalized partial fixture only: full lineage separately checks issuance.
 assert.equal(review({...fixture,commits:ancestor('uncertain'),attempts:[admit,late]}).linkedOutcomes,1);
});
test('duplicate namespace dispatch rejected by normalized binding core',()=>{
 const duplicate={...commits[2],commitId:id(130),ordinal:4};
 const c=[...commits.slice(0,3),duplicate,...commits.slice(3).map(v=>({...v,ordinal:v.ordinal+1}))];
 assert.throws(()=>review({...fixture,commits:c}));
});
