import test from 'node:test';
import assert from 'node:assert/strict';
import {chronologyGenesis,chronologyCommitDigest} from '../src/storage/workflow-commit-chronology-review.ts';
import {prepareBoundDispatchHandoff} from '../src/storage/workflow-dispatch-handoff-review.ts';
import {prepareNamespaceIssuanceAttempt as prepare,namespaceIssuanceCheckpoint as checkpoint,reviewNamespaceIssuanceBindings as review} from '../src/storage/workflow-namespace-issuance-review.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(x:string)=>x.repeat(64),ns=h('a'),req=h('b'),proof=h('c');
const event=(sequence:number,kind:string,fields:Record<string,unknown>,epoch=1)=>({namespaceDigest:ns,sequence,epoch,kind,...fields});
const step=(sequence:number,kind:string,record:number,extra:Record<string,unknown>={},epoch=1)=>event(sequence,kind,{recordId:id(record),requestDigest:req,...extra},epoch);
const auth=step(2,'admit',2,{parentId:id(1),operation:'b2_authorize_account',objectId:null,physicalDigest:null,sessionDigest:null});
const bucket=step(5,'admit',3,{parentId:id(2),operation:'b2_get_upload_url',objectId:null,physicalDigest:null,sessionDigest:null});
const tokenProof={outcomeDigest:proof,drainDigest:h('d'),inventoryDigest:h('e'),unusableDigest:h('f')};
const events=[event(1,'register-key',{keyRef:id(1),role:'transfer'}),auth,step(3,'dispatch',2),step(4,'issued',2,{outcomeDigest:proof}),bucket,step(6,'dispatch',3),event(7,'retire-key',{keyRef:id(1),evidenceDigest:proof}),event(8,'register-key',{keyRef:id(4),role:'transfer'}),event(9,'begin-barrier',{barrierId:id(5)}),step(10,'uncertain',3,{},2),step(11,'issued',3,{outcomeDigest:proof},2),step(12,'close',3,tokenProof,2),step(13,'close',2,tokenProof,2)];
function transcript(namespaceEvents:readonly unknown[]=events){
 const members:readonly unknown[]=[];let previousDigest=chronologyGenesis(ns,1,members);
 const commits=namespaceEvents.map((namespaceEvent,i)=>{const c={commitId:id(100+i),ordinal:i+1,previousDigest,namespaceEvent,objectId:null,objectEvent:null};previousDigest=chronologyCommitDigest(c);return c;});
 return {namespaceDigest:ns,membershipRevision:1,members,namespaceEvents,objects:[],commits,checkpoint:{commitCount:commits.length,headDigest:previousDigest}};
}
const chronology=transcript();
function request(ordinal:number,node:number,transition:string,source=chronology){
 const c=source.commits[ordinal-1],e=c.namespaceEvent as Record<string,unknown>;
 return {attemptId:c.commitId,namespaceDigest:ns,membershipRevision:1,operationId:id(node),parentId:id(node===2?1:2),keyRef:id(1),operation:node===2?'b2_authorize_account':'b2_get_upload_url',requestDigest:req,transition,namespaceSequence:e.sequence,namespaceEpoch:e.epoch,actorId:id(90),sessionId:id(91),previousCommitDigest:c.previousDigest,nextCommitDigest:chronologyCommitDigest(c)};
}
function observations(raw:unknown,kind='committed'){
 const p=prepare(raw);return [{kind:'submitted',proposalDigest:p.proposalDigest,result:null},{kind:'response',proposalDigest:p.proposalDigest,result:{attemptId:p.request.attemptId,proposalDigest:p.proposalDigest,kind,recordId:p.request.attemptId,evidenceDigest:proof}}];
}
function row(ordinal:number,node:number,transition:string,positions:readonly number[]|null=null,source=chronology){
 const r=request(ordinal,node,transition,source),p=prepare(r),obs=observations(r);
 if(!positions)return {request:r,observations:obs,handoff:null};
 const metadata={handoffId:id(200+node),ownerInstanceId:id(220+node),transportDigest:h('f')};
 const hd=prepareBoundDispatchHandoff(p,obs,metadata).handoffDigest;
 const he=(sequence:number,kind:string,proof:unknown)=>({handoffDigest:hd,ownerInstanceId:metadata.ownerInstanceId,sequence,kind,proof});
 return {request:r,observations:obs,handoff:{metadata,positions,history:[he(1,'claim',{claimRecordDigest:proof}),he(2,'send-boundary',{sendMarkerDigest:proof}),he(3,'response',{handoffDigest:hd,recordId:id(240+node),outcomeDigest:proof})]}};
}
const rows=[row(2,2,'admit'),row(3,2,'dispatch',[3,3,3]),row(5,3,'admit'),row(6,3,'dispatch',[6,6,10]),row(10,3,'uncertain')];
function input(attempts:readonly unknown[]=rows,source=chronology){return {chronology:source,attempts,checkpoint:checkpoint(source.checkpoint.headDigest,attempts)};}
test('account and bucket issuance bind actual namespace commits without object identity',()=>{
 const r=review(input());assert.deepEqual([r.committed,r.dispatchCount,r.linkedOutcomes,r.heldDispatches],[5,2,4,0]);assert.equal(r.execution,'disabled');assert.ok(Object.isFrozen(r));
 assert.throws(()=>prepare({...rows[0].request,objectId:id(99)}));assert.throws(()=>prepare({...rows[0].request,operation:'b2_get_upload_part_url'}));
});
test('all exact namespace proposal fields are bound to the commit chain',()=>{
 for(const patch of [{parentId:id(99),keyRef:id(99)},{nextCommitDigest:h('a')},{namespaceSequence:4},{requestDigest:h('e')},{membershipRevision:2}]){
  const r={...rows[0].request,...patch};assert.throws(()=>review(input([{...rows[0],request:r,observations:observations(r)},...rows.slice(1)])),JSON.stringify(patch));
 }
 const changed={...rows[0].request,actorId:id(99)};assert.notEqual(prepare(changed).proposalDigest,prepare(rows[0].request).proposalDigest);
 assert.throws(()=>review(input([{...rows[0],request:changed},...rows.slice(1)])));
});
test('independent inventory checkpoint and exact one-to-one committed binding',()=>{
 const f=input();assert.throws(()=>review({...f,attempts:rows.slice(0,-1)}));assert.throws(()=>review(input(rows.slice(0,-1))));assert.throws(()=>input([...rows,rows[0]]));
});
test('unmatched unknown and rejected submissions remain visible',()=>{
 const r={...rows[0].request,attemptId:id(300)},p=prepare(r),u={request:r,observations:[{kind:'submitted',proposalDigest:p.proposalDigest,result:null}],handoff:null};
 const rr={...r,attemptId:id(301)},reject={request:rr,observations:observations(rr,'rejected-final'),handoff:null};
 const res=review(input([...rows,u,reject]));assert.equal(res.unknown,1);assert.equal(res.rejected,1);
 assert.throws(()=>review(input([{...rows[0],observations:rows[0].observations.slice(0,1)},...rows.slice(1)])));
});
test('retirement, barrier and uncertainty block new send boundary, but allow late observation',()=>{
 const r=rows[3],h0=r.handoff!;
 for(const positions of [[6,7,10],[6,9,10],[6,10,10],[5,6,10],[6,6,11]])assert.throws(()=>review(input([...rows.slice(0,3),{...r,handoff:{...h0,positions}},rows[4]])));
 assert.equal(review(input()).linkedOutcomes,4);
});
test('missing, late or contradictory transport outcome cannot explain issuance',()=>{
 const r=rows[3],h0=r.handoff!;const e=h0.history[2],p=e.proof as Record<string,unknown>;
 for(const handoff of [null,{...h0,history:h0.history.slice(0,2),positions:[6,6]}, {...h0,history:[...h0.history.slice(0,2),{...e,proof:null}, {...e,sequence:4}],positions:[6,6,10,10]}, {...h0,history:[...h0.history,{...e,kind:'reconciliation',sequence:4,proof:{...p,outcomeDigest:h('d')}}],positions:[6,6,10,10]}])assert.throws(()=>review(input([...rows.slice(0,3),{...r,handoff},rows[4]])));
});
test('missing open handoff stays held; no synthetic closure is inferred',()=>{
 const source=transcript(events.slice(0,6)),a=[row(2,2,'admit',null,source),row(3,2,'dispatch',[3,3,3],source),row(5,3,'admit',null,source),row(6,3,'dispatch',null,source)];
 const r=review(input(a,source));assert.equal(r.heldDispatches,1);assert.equal(r.linkedOutcomes,1);
});
test('duplicate handoff identity and malformed records rejected',()=>{
 const r=rows[3],h0=r.handoff!;const metadata={...h0.metadata,handoffId:rows[1].handoff!.metadata.handoffId};
 assert.throws(()=>review(input([...rows.slice(0,3),{...r,handoff:{...h0,metadata}},rows[4]])));
 const malicious={...rows[0].request};Object.defineProperty(malicious,'requestDigest',{enumerable:true,get(){throw Error('getter');}});assert.throws(()=>prepare(malicious));
});
test('full namespace lineage requires descendant closure and token evidence',()=>{
 assert.equal(review(input()).outstandingNamespaceRecords,0);
 const premature=[...events.slice(0,11),{...events[12],sequence:12},{...events[11],sequence:13}];
 const invalid=transcript(premature);assert.throws(()=>review(input(rows,invalid)),/CREDENTIAL_LINEAGE_INVALID/);
 const missing=transcript(events.map((e,i)=>i===11?{...e,unusableDigest:null}:e));assert.throws(()=>review(input(rows,missing)),/CREDENTIAL_LINEAGE_INVALID/);
 const wrongRole=transcript(events.map((e,i)=>i===0?{...e,role:'inspection'}:e));assert.throws(()=>review(input(rows,wrongRole)),/CREDENTIAL_LINEAGE_INVALID/);
});
test('parent issuance after uncertainty allows a later child while root remains active',()=>{
 const ev=[...events.slice(0,3),step(4,'uncertain',2),...events.slice(3)].map((e,i)=>({...e,sequence:i+1}));
 const source=transcript(ev),a=[row(2,2,'admit',null,source),row(3,2,'dispatch',[3,3,4],source),row(4,2,'uncertain',null,source),row(6,3,'admit',null,source),row(7,3,'dispatch',[7,7,11],source),row(11,3,'uncertain',null,source)];
 assert.equal(review(input(a,source)).linkedOutcomes,4);
});
