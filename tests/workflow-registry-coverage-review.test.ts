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
function request(ordinal:number,node:number,transition:string,source: {commits: readonly {commitId:string;namespaceEvent:unknown;previousDigest:string;ordinal:number;objectId:unknown;objectEvent:unknown}[]}=chronology){
 const c=source.commits[ordinal-1],e=c.namespaceEvent as Record<string,unknown>;
 return {attemptId:c.commitId,namespaceDigest:ns,membershipRevision:1,operationId:id(node),parentId:id(node===2?1:2),keyRef:id(1),operation:node===2?'b2_authorize_account':'b2_get_upload_url',requestDigest:req,transition,namespaceSequence:e.sequence,namespaceEpoch:e.epoch,actorId:id(90),sessionId:id(91),previousCommitDigest:c.previousDigest,nextCommitDigest:chronologyCommitDigest(c)};
}
function observations(raw:unknown,kind='committed'){
 const p=prepare(raw);return [{kind:'submitted',proposalDigest:p.proposalDigest,result:null},{kind:'response',proposalDigest:p.proposalDigest,result:{attemptId:p.request.attemptId,proposalDigest:p.proposalDigest,kind,recordId:p.request.attemptId,evidenceDigest:proof}}];
}
function row(ordinal:number,node:number,transition:string,positions:readonly number[]|null=null,source: {commits: readonly {commitId:string;namespaceEvent:unknown;previousDigest:string;ordinal:number;objectId:unknown;objectEvent:unknown}[]}=chronology){
 const r=request(ordinal,node,transition,source),p=prepare(r),obs=observations(r);
 if(!positions)return {request:r,observations:obs,handoff:null};
 const metadata={handoffId:id(200+node),ownerInstanceId:id(220+node),transportDigest:h('f')};
 const hd=prepareBoundDispatchHandoff(p,obs,metadata).handoffDigest;
 const he=(sequence:number,kind:string,proof:unknown)=>({handoffDigest:hd,ownerInstanceId:metadata.ownerInstanceId,sequence,kind,proof});
 return {request:r,observations:obs,handoff:{metadata,positions,history:[he(1,'claim',{claimRecordDigest:proof}),he(2,'send-boundary',{sendMarkerDigest:proof}),he(3,'response',{handoffDigest:hd,recordId:id(240+node),outcomeDigest:proof})]}};
}
const rows=[row(2,2,'admit'),row(3,2,'dispatch',[3,3,3]),row(5,3,'admit'),row(6,3,'dispatch',[6,6,10]),row(10,3,'uncertain')];
function input(attempts:readonly unknown[]=rows,source=chronology){return {chronology:source,attempts,checkpoint:checkpoint(source.checkpoint.headDigest,attempts)};}
import {crossLaneInventoryCheckpoint} from '../src/storage/workflow-cross-lane-inventory-review.ts';
import {prepareAdmissionOutcomeReview} from "../src/storage/workflow-admission-outcome-review.ts";
import {deriveNamespaceRegistryCoverage as derive,reviewRegistryCoverage as coverage} from '../src/storage/workflow-registry-coverage-review.ts';
const stream=id(900);
function snapshot(namespaceAttempts:readonly unknown[]=rows){return {namespaceId:id(800),chronology,physicalObjects:[],pairedAttempts:[],namespaceAttempts,inventoryCheckpoint:crossLaneInventoryCheckpoint(chronology.checkpoint.headDigest,[],namespaceAttempts)};}
function registry(s:ReturnType<typeof snapshot>){
 const pending=[...derive(s).allocations],done=new Set<string>(),claims=[];
 while(pending.length){const i=pending.findIndex(a=>a.ownerId===null||done.has(a.ownerId));if(i<0)throw Error('owner cycle');const [a]=pending.splice(i,1);done.add(a.id);claims.push({...a,ordinal:claims.length+1});}return claims;
}
const s=snapshot(),claims=registry(s);
test('derived registry covers namespace, roots, credential records, attempts, commits and handoffs',()=>{
 const r=coverage(stream,claims,[s]);assert.equal(r.registryCount,23);assert.equal(r.manifests[0].namespaceCount,5);assert.equal(r.execution,'disabled');assert.ok(Object.isFrozen(r.manifests));
 assert.equal(review(input()).dispatchCount,2);
});
test('missing and extraneous allocations fail exact coverage',()=>{
 assert.throws(()=>coverage(stream,claims.slice(0,-1),[s]));assert.throws(()=>coverage(stream,[...claims,{ordinal:claims.length+1,id:id(999),kind:'journal-commit',namespaceDigest:ns,ownerId:null,bindingDigest:proof}],[s]));
});
test('substituted binding digest or owner fails coverage even if registry shape is valid',()=>{
 assert.throws(()=>coverage(stream,claims.map(a=>a.kind==='credential-root'?{...a,bindingDigest:h('9')}:a),[s]));
 assert.throws(()=>coverage(stream,claims.map(a=>a.kind==='attempt-commit'&&a.ownerId===id(3)?{...a,ownerId:id(2)}:a),[s]));
});
test('unresolved submitted attempt remains allocated and cannot disappear',()=>{
 const request={...rows[0].request,attemptId:id(600)},p=prepare(request),u={request,observations:[{kind:'submitted',proposalDigest:p.proposalDigest,result:null}],handoff:null};
 const next=snapshot([...rows,u]),nextClaims=registry(next);assert.equal(coverage(stream,nextClaims,[next]).manifests[0].namespaceCount,6);
 assert.throws(()=>coverage(stream,nextClaims,[s]));assert.throws(()=>coverage(stream,claims,[next]));
});
test('missing attempt and namespace snapshot fail coverage',()=>{
 assert.throws(()=>derive(snapshot(rows.slice(0,-1))));assert.throws(()=>coverage(stream,claims,[]));assert.throws(()=>coverage(stream,claims,[s,s]));
});
test('unexplained physical membership and unused operation allocation are held',()=>{
 assert.throws(()=>derive({...s,physicalObjects:[{objectId:id(700),physicalDigest:proof}]}));
 const request={...rows[0].request,attemptId:id(600),operationId:id(601)},p=prepare(request);
 assert.throws(()=>derive(snapshot([...rows,{request,observations:[{kind:'submitted',proposalDigest:p.proposalDigest,result:null}],handoff:null}])));
});
test('empty member journals still require exact physical object allocation across namespaces',()=>{
 function emptySnapshot(namespaceDigest:string,namespaceId:string,objectId:string,physicalDigest:string){
  const members=[{objectId,identityDigest:h('d')}],head=chronologyGenesis(namespaceDigest,1,members);
  return {namespaceId,chronology:{namespaceDigest,membershipRevision:1,members,namespaceEvents:[],objects:[{...members[0],events:[]}],commits:[],checkpoint:{commitCount:0,headDigest:head}},physicalObjects:[{objectId,physicalDigest}],pairedAttempts:[],namespaceAttempts:[],inventoryCheckpoint:crossLaneInventoryCheckpoint(head,[],[])};
 }
 const a=emptySnapshot(ns,id(810),id(811),h('e')),b=emptySnapshot(h('f'),id(820),id(821),h('d'));
 const registry=[...derive(a).allocations,...derive(b).allocations].map((v,i)=>({...v,ordinal:i+1}));
 assert.equal(coverage(stream,registry,[a,b]).manifests.length,2);
 const alias=emptySnapshot(h('f'),id(820),id(821),h('e'));
 const duplicate=[...derive(a).allocations,...derive(alias).allocations].map((v,i)=>({...v,ordinal:i+1}));
 assert.throws(()=>coverage(stream,duplicate,[a,alias]));
 assert.throws(()=>coverage(stream,registry,[a,{...b,physicalObjects:[{objectId:id(821),physicalDigest:h('e')}]}]));
});
test('conflicting receipt evidence remains pinned by inventory without reallocating record identity',()=>{
 const request={...rows[0].request,attemptId:id(600)},p=prepare(request),obs=observations(request,'rejected-final');
 const receipt={...obs[1],result:{...obs[1].result,recordId:id(601)}};
 const rejected={request,observations:[obs[0],receipt],handoff:null};
 const first=snapshot([...rows,rejected]),firstClaims=registry(first);
 const later=snapshot([...rows,{...rejected,observations:[...rejected.observations,{...receipt,kind:'reconciliation',result:{...receipt.result,evidenceDigest:h('d')}}]}]);
 const a=coverage(stream,firstClaims,[first]),b=coverage(stream,firstClaims,[later]);
 assert.equal(a.registryHead,b.registryHead);assert.notEqual(a.manifests[0].inventoryDigest,b.manifests[0].inventoryDigest);
});
test('paired writer allocation shares attempt/commit identity and matches physical membership',()=>{
 const objectId=id(710),physicalDigest=h('e'),identityDigest=h('d'),operationId=id(711),members=[{objectId,identityDigest}];
 const n=[...events.slice(0,7).filter(e=>e.kind!=='retire-key'),step(7,'issued',3,{outcomeDigest:proof}),step(8,'admit',711,{parentId:id(3),operation:'b2_upload_file',objectId,physicalDigest,sessionDigest:null}),step(9,'dispatch',711)];
 const o=[{kind:'admit',sequence:1,epoch:1,operationId,requestDigest:req},{kind:'dispatch',sequence:2,epoch:1,operationId,requestDigest:req}];
 let previousDigest=chronologyGenesis(ns,1,members);const commits=n.map((namespaceEvent,i)=>{const objectEvent=i>=7?o[i-7]:null;const c={commitId:id(100+i),ordinal:i+1,previousDigest,namespaceEvent,objectId:objectEvent?objectId:null,objectEvent};previousDigest=chronologyCommitDigest(c);return c;});
 const source={namespaceDigest:ns,membershipRevision:1,members,namespaceEvents:n,objects:[{...members[0],events:o}],commits,checkpoint:{commitCount:commits.length,headDigest:previousDigest}};
 const namespaceAttempts=[row(2,2,'admit',null,source),row(3,2,'dispatch',[3,3,3],source),row(5,3,'admit',null,source),row(6,3,'dispatch',[6,6,6],source)];
 const pairedAttempts=['admit','dispatch'].map((transition,i)=>{const request={attemptId:commits[7+i].commitId,operationId,namespaceDigest:ns,objectId,identityDigest,membershipRevision:1,actorId:id(90),sessionId:id(91),transition,requestDigest:req,expectedJoinedDigest:h('a'),nextJoinedDigest:h('b'),namespaceSequence:8+i,namespaceEpoch:1,objectSequence:1+i,objectEpoch:1};const p=prepareAdmissionOutcomeReview(request);return {request,observations:[{kind:'submitted',proposalDigest:p.proposalDigest,result:null},{kind:'response',proposalDigest:p.proposalDigest,result:{attemptId:request.attemptId,proposalDigest:p.proposalDigest,kind:'committed',recordId:request.attemptId,evidenceDigest:proof}}],handoff:null};});
 const mixed={namespaceId:id(800),chronology:source,physicalObjects:[{objectId,physicalDigest}],pairedAttempts,namespaceAttempts,inventoryCheckpoint:crossLaneInventoryCheckpoint(previousDigest,pairedAttempts,namespaceAttempts)};
 const d=derive(mixed);assert.equal(d.manifest.pairedCount,2);assert.equal(d.allocations.find(x=>x.id===operationId)?.kind,'writer-operation');assert.equal(d.allocations.find(x=>x.id===commits[7].commitId)?.ownerId,operationId);
 assert.throws(()=>derive({...mixed,physicalObjects:[{objectId,physicalDigest:h('f')}]}));
});
