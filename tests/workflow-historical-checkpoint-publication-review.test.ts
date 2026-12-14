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
import {generateKeyPairSync,sign} from 'node:crypto';
import {checkpointGenesis,checkpointRecordDigest,checkpointSigningMessage} from '../src/storage/workflow-checkpoint-lifecycle-review.ts';
import {reviewHistoricalCheckpointPublication as publish} from '../src/storage/workflow-historical-checkpoint-publication-review.ts';
const {privateKey,publicKey}=generateKeyPairSync('ed25519');
const issuerId=id(901),publicKeySpkiHex=publicKey.export({format:'der',type:'spki'}).toString('hex'),now=1800000000000;
const genesis=checkpointGenesis(stream,issuerId,publicKeySpkiHex);
const oldChronology=transcript(events.slice(0,6));
const pendingRequest={...rows[0].request,attemptId:id(600)},pendingProposal=prepare(pendingRequest);
const pending={request:pendingRequest,observations:[{kind:'submitted',proposalDigest:pendingProposal.proposalDigest,result:null}],handoff:null};
const rejected={...pending,observations:observations(pendingRequest,'rejected-final')};
const bucketHandoff=rows[3].handoff!;
const oldRows=[...rows.slice(0,3),{...rows[3],handoff:{...bucketHandoff,history:bucketHandoff.history.slice(0,2),positions:[6,6]}},pending];
const newRows=[...rows,rejected];
function projection(source:typeof chronology,namespaceAttempts:readonly unknown[]){return {...snapshot(namespaceAttempts),chronology:source,inventoryCheckpoint:crossLaneInventoryCheckpoint(source.checkpoint.headDigest,[],namespaceAttempts)};}
const before=projection(oldChronology,oldRows),after=projection(chronology,newRows);
const oldClaims=registry(before);
function appendClaims(next:typeof before){
 const oldIds=new Set(oldClaims.map(c=>c.id)),remaining=derive(next).allocations.filter(c=>!oldIds.has(c.id));
 const result=[...oldClaims];const seen=new Set(oldIds);
 while(remaining.length){const i=remaining.findIndex(c=>c.ownerId===null||seen.has(c.ownerId));if(i<0)throw Error('owner cycle');const [c]=remaining.splice(i,1);seen.add(c.id);result.push({...c,ordinal:result.length+1});}return result;
}
function signed(body:Record<string,unknown>){return {body,signature:sign(null,Buffer.from(checkpointSigningMessage(body)),privateKey).toString('hex')};}
function revision(snapshot:typeof before,claims:ReturnType<typeof registry>,n:number,previousDigest:string,joinedDigest:string){
 const c=coverage(stream,claims,[snapshot]);return signed({streamId:stream,issuerId,revision:n,previousDigest,registryCount:c.registryCount,registryHead:c.registryHead,namespaces:c.manifests.map(m=>({...m,joinedDigest})),issuedAt:now-(n===1?20000:1000),expiresAt:now+(n===1?-10000:10000)});
}
const first=revision(before,oldClaims,1,genesis,h('1'));
const trust={streamId:stream,issuerId,publicKeySpkiHex,expectedRevision:1,expectedCheckpointDigest:checkpointRecordDigest(first)};
function fixture(next=after,prior=before){
 const registry=appendClaims(next),candidate=revision(next,registry,2,trust.expectedCheckpointDigest,h('2'));
 return {trust,registry,history:[first,candidate],before:[{projection:prior,joinedDigest:h('1')}],after:[{projection:next,joinedDigest:h('2')}],now};
}
test('next signed candidate preserves exact history and unresolved attempt evidence',()=>{
 const f=fixture(),r=publish(f);assert.equal(r.expectedRevision,1);assert.equal(r.candidateRevision,2);assert.equal(r.candidateDigest,checkpointRecordDigest(f.history[1]));assert.equal(r.execution,'disabled');assert.ok(Object.isFrozen(r));
});
test('genesis publication requires independent genesis pin and no predecessor inventory',()=>{
 const f={trust:{...trust,expectedRevision:0,expectedCheckpointDigest:genesis},registry:oldClaims,history:[revision(before,oldClaims,1,genesis,h('1'))],before:[],after:[{projection:before,joinedDigest:h('1')}],now};
 // Re-sign with current expiry for the genesis candidate.
 f.history=[signed({...f.history[0].body,issuedAt:now-1000,expiresAt:now+10000})];assert.equal(publish(f).candidateRevision,1);
 assert.throws(()=>publish({...f,trust:{...f.trust,expectedCheckpointDigest:h('f')}}));assert.throws(()=>publish({...f,before:f.after}));
});
test('signed successor cannot replace a pinned predecessor or substitute predecessor manifest',()=>{
 const f=fixture();assert.throws(()=>publish({...f,trust:{...trust,expectedCheckpointDigest:h('f')}}));assert.throws(()=>publish({...f,before:[{projection:before,joinedDigest:h('f')}]}));
 const fork=signed({...first.body,issuedAt:now-21000});assert.throws(()=>publish({...f,history:[fork,f.history[1]]}));
});
test('correctly signed candidate cannot rewrite prior receipt evidence',()=>{
 const changed={...newRows[0],observations:newRows[0].observations.map((o,i)=>i===1?{...o,result:{...o.result,evidenceDigest:h('e')}}:o)};
 const f=fixture(projection(chronology,[changed,...newRows.slice(1)]));assert.throws(()=>publish(f),/HISTORICAL_CHECKPOINT_INVALID/);
});
test('correctly signed candidate cannot rewrite prior handoff evidence or positions',()=>{
 const r=rows[3],h0=r.handoff!;for(const handoff of [{...h0,history:[{...h0.history[0],proof:{claimRecordDigest:h('e')}},...h0.history.slice(1)]},{...h0,positions:[5,6,10]}]){
  assert.throws(()=>publish(fixture(projection(chronology,[...rows.slice(0,3),{...r,handoff},rows[4],rejected]))),/HISTORICAL_CHECKPOINT_INVALID/);
 }
});
test('new monotonic observations cannot be inserted into earlier checkpointed commit positions',()=>{
 const r=rows[1],h0=r.handoff!,extra={...h0.history[2],kind:'reconciliation',sequence:4};
 const withPosition=(p:number)=>projection(chronology,[rows[0],{...r,handoff:{...h0,history:[...h0.history,extra],positions:[3,3,3,p]}},...newRows.slice(2)]);
 assert.throws(()=>publish(fixture(withPosition(5))),/HISTORICAL_CHECKPOINT_INVALID/);
 assert.equal(publish(fixture(withPosition(6))).candidateRevision,2);
});
test('unresolved record cannot disappear even in a newly signed candidate',()=>{
 const f=fixture();assert.throws(()=>publish({...f,after:[{projection:projection(chronology,rows),joinedDigest:h('2')}]}));
});
test('candidate signature, freshness and manifest are independently checked',()=>{
 const f=fixture();const wrong=generateKeyPairSync('ed25519');const bad={...f.history[1],signature:sign(null,Buffer.from(checkpointSigningMessage(f.history[1].body)),wrong.privateKey).toString('hex')};
 assert.throws(()=>publish({...f,history:[first,bad]}));assert.throws(()=>publish({...f,now:now+10001}));assert.throws(()=>publish({...f,after:[{projection:after,joinedDigest:h('f')}]}));
});
test('signed candidate cannot record a send boundary for a retired root',()=>{
 const r=rows[3],h0=r.handoff!;
 // Start with a pinned predecessor which recorded only the ownership claim.
 const prior=projection(oldChronology,[...oldRows.slice(0,3),{...r,handoff:{...h0,history:h0.history.slice(0,1),positions:[6]}},pending]);
 const next=projection(chronology,[...rows.slice(0,3),{...r,handoff:{...h0,positions:[6,7,10]}},rows[4],rejected]);
 const priorClaims=registry(prior),priorRecord=revision(prior,priorClaims,1,genesis,h('1'));
 const nextClaims=appendClaims(next),pin=checkpointRecordDigest(priorRecord);
 const candidate=revision(next,nextClaims,2,pin,h('2'));
 assert.throws(()=>publish({trust:{...trust,expectedCheckpointDigest:pin},registry:nextClaims,history:[priorRecord,candidate],before:[{projection:prior,joinedDigest:h('1')}],after:[{projection:next,joinedDigest:h('2')}],now}),/NAMESPACE_ISSUANCE_REVIEW_INVALID/);
});
test('signed candidate cannot explain issuance with an observation after the issued commit',()=>{
 const r=rows[3],h0=r.handoff!;
 const next=projection(chronology,[...rows.slice(0,3),{...r,handoff:{...h0,positions:[6,6,11]}},rows[4],rejected]);
 assert.throws(()=>publish(fixture(next)),/NAMESPACE_ISSUANCE_REVIEW_INVALID/);
});
test('signed candidate cannot replace a new namespace commit digest with a fabricated proposal reference',()=>{
 const request={...rows[4].request,nextCommitDigest:h('9')};
 const next=projection(chronology,[...rows.slice(0,4),{...rows[4],request,observations:observations(request)},rejected]);
 assert.throws(()=>publish(fixture(next)),/NAMESPACE_ISSUANCE_REVIEW_INVALID/);
});
test('signed candidate cannot close an issuance with an unresolved handoff',()=>{
 const r=rows[3],h0=r.handoff!,next=projection(chronology,[...rows.slice(0,3),{...r,handoff:{...h0,history:h0.history.slice(0,2),positions:[6,6]}},rows[4],rejected]);
 assert.throws(()=>publish(fixture(next)));
});
