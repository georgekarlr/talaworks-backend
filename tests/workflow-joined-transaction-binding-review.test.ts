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
import {chronologyGenesis,chronologyCommitDigest} from '../src/storage/workflow-commit-chronology-review.ts';
import {prepareUnifiedWriterAttempt} from '../src/storage/workflow-unified-writer-review.ts';
import {prepareDispatchHandoffReview} from '../src/storage/workflow-dispatch-handoff-review.ts';
import {transactionBindingCheckpoint,reviewJoinedTransactionBindings as bind} from '../src/storage/workflow-joined-transaction-binding-review.ts';
const context={actorId:id(91),sessionId:id(92),membershipRevision:1};
const p1=prepareUnifiedWriterAttempt({before:empty,expectedJoinedDigest:review(empty).joinedDigest,objectId:a.scope.objectId,namespaceCommand:nAdmit,objectCommand:oAdmit,context:{...context,attemptId:id(107)}});
const p2=prepareUnifiedWriterAttempt({before:admitted,expectedJoinedDigest:review(admitted).joinedDigest,objectId:a.scope.objectId,namespaceCommand:nDispatch,objectCommand:oDispatch,context:{...context,attemptId:id(108)}});
function observed(p:typeof p1){
 return [{kind:'submitted',proposalDigest:p.proposalDigest,result:null},{kind:'response',proposalDigest:p.proposalDigest,result:{attemptId:p.request.attemptId,proposalDigest:p.proposalDigest,kind:'committed',recordId:p.request.attemptId,evidenceDigest:proof}}];
}
const obs1=observed(p1),obs2=observed(p2);
const metadata={handoffId:id(94),ownerInstanceId:id(95),transportDigest:h('f')};
const hd=prepareDispatchHandoffReview(p2.request,obs2,metadata).handoffDigest;
const he=(sequence:number,kind:string,proof:unknown)=>({sequence,kind,proof,handoffDigest:hd,ownerInstanceId:metadata.ownerInstanceId});
const handoff={metadata,history:[he(1,'claim',{claimRecordDigest:proof}),he(2,'send-boundary',{sendMarkerDigest:proof}),he(3,'response',{handoffDigest:hd,recordId:id(96),outcomeDigest:proof})],positions:[9,9,9]};
const c={identityDigest:member(a).identityDigest,operationId:id(7),requestDigest:req,role:'d3-workflow',operationClass:'single-upload',admittedSequence:1,dispatchSequence:2,closureSequence:3,kind:'conclude',proof:{providerOutcomeDigest:proof,inflightDrainDigest:proof}};
const final=withEvents([...dispatched.namespaceEvents,step(10,'close',id(7),{outcomeDigest:proof,drainDigest:proof,unusableDigest:null,inventoryDigest:null})],[...dispatched.objects[0].events,oe(3,'conclude',{operationId:id(7),requestDigest:req,evidenceDigest:writerClosureReference(c)})],[c]);
let previousDigest=chronologyGenesis(ns,1,final.members);
const commits=final.namespaceEvents.map((namespaceEvent,i)=>{
 const objectEvent=i<7?null:final.objects[0].events[i-7];
 const commit={commitId:id(100+i),ordinal:i+1,previousDigest,namespaceEvent,objectId:objectEvent===null?null:a.scope.objectId,objectEvent};
 previousDigest=chronologyCommitDigest(commit);return commit;
});
const checkpoint={commitCount:commits.length,headDigest:previousDigest};
const rows=[{request:p1.request,observations:obs1,handoff:null},{request:p2.request,observations:obs2,handoff}];
function input(attempts:unknown=rows){return {joined:final,membershipRevision:1,commits,checkpoint,attempts,bindingCheckpoint:transactionBindingCheckpoint(checkpoint.headDigest,attempts)};}
test('committed proposals derive from historical prefixes and bind closure outcome',()=>{const r=bind(input());assert.equal(r.binding.committed,2);assert.equal(r.binding.linkedOutcomes,1);assert.equal(r.execution,'disabled');});
test('missing attempt checkpoint or late outcome position cannot satisfy closure',()=>{
 const f=input();assert.throws(()=>bind({...f,attempts:[rows[0]]}));
 assert.throws(()=>bind(input([rows[0],{...rows[1],handoff:{...handoff,positions:[9,9,10]}}])));
});
