import test from 'node:test';
import assert from 'node:assert/strict';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';
import {resolveFencingIdentity,fencingReviewHead} from '../src/storage/workflow-writer-fencing-transaction.ts';
import {writerClosureReference} from '../src/storage/workflow-writer-fencing-evidence.ts';
import {reviewJoinedFencing as review,planJoinedWriterAppend as append} from '../src/storage/workflow-joined-fencing-review.ts';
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
const reject=(v:Parameters<typeof review>[0])=>assert.throws(()=>review(v));
test('namespace-only issuance does not fabricate object operations',()=>{
 const r=review(empty);assert.equal(r.linkedOperations,0);assert.equal(r.outstandingNamespaceRecords,2);assert.equal(r.status,'review-only');
 assert.equal(review({...empty,members:[...empty.members].reverse(),objects:[...empty.objects].reverse()}).joinedDigest,r.joinedDigest);
});
test('membership omission, replacement and duplicate journal denied',()=>{
 reject({...empty,objects:[empty.objects[0]]});
 reject({...empty,objects:[empty.objects[0],empty.objects[0]]});
 reject({...empty,members:[member(a),{...member(b),identityDigest:proof}]});
});
test('one-to-one operation linkage, exact physical identity and class',()=>{
 assert.equal(review(admitted).linkedOperations,1);
 reject(withEvents(admitted.namespaceEvents,[]));reject(withEvents(initial,admitted.objects[0].events));
 reject(withEvents([...initial,ne(8,'admit',{...nAdmit,physicalDigest:proof})],admitted.objects[0].events));
 reject(withEvents(admitted.namespaceEvents,[oe(1,'admit',{...oAdmit,operationClass:'upload-token'})]));
 reject(withEvents(admitted.namespaceEvents,[oe(1,'admit',{...oAdmit,role:'maintenance'})]));
});
test('paired append binds both heads and produces matching immutable events',()=>{
 const h0=review(empty),p=append(empty,h0.joinedDigest,a.scope.objectId,nAdmit,oAdmit);
 assert.equal(p.nextDigest,review(admitted).joinedDigest);assert.ok(Object.isFrozen(p)&&Object.isFrozen(p.namespaceEvent)&&Object.isFrozen(p.objectEvent));
 assert.throws(()=>append(admitted,h0.joinedDigest,a.scope.objectId,nDispatch,oDispatch));
 assert.throws(()=>append(empty,h0.joinedDigest,a.scope.objectId,nAdmit,{...oAdmit,operationId:id(99)}));
 const q=append(admitted,p.nextDigest,a.scope.objectId,nDispatch,oDispatch);assert.equal(q.nextDigest,review(dispatched).joinedDigest);
});
test('uncertainty histories must match; no one-sided dispatch',()=>{
 reject(withEvents(dispatched.namespaceEvents,admitted.objects[0].events));
 const h0=review(dispatched),p=append(dispatched,h0.joinedDigest,a.scope.objectId,nUncertain,oUncertain);
 assert.equal(p.nextDigest,review(withEvents([...dispatched.namespaceEvents,ne(10,'uncertain',nUncertain)],[...dispatched.objects[0].events,oe(3,'uncertain',oUncertain)])).joinedDigest);
 reject(withEvents([...dispatched.namespaceEvents,ne(10,'uncertain',nUncertain)],dispatched.objects[0].events));
});
test('namespace barrier blocks dispatch; object fence requires namespace barrier',()=>{
 const fence=oe(2,'begin-fence',{fenceId:id(80),jobId:id(81),actorId:id(82),sessionId:id(83)});
 reject(withEvents(admitted.namespaceEvents,[...admitted.objects[0].events,fence]));
 const closing=withEvents([...admitted.namespaceEvents,ne(9,'begin-barrier',{barrierId:id(84)})],[...admitted.objects[0].events,fence]);
 assert.equal(review(closing).barrierId,id(84));
 assert.throws(()=>append(closing,review(closing).joinedDigest,a.scope.objectId,nDispatch,oDispatch));
});
test('paired closure requires recomputed evidence reference and exact common proof fields',()=>{
 const c={identityDigest:member(a).identityDigest,operationId:id(7),requestDigest:req,role:'d3-workflow',operationClass:'single-upload',admittedSequence:1,dispatchSequence:2,closureSequence:3,kind:'conclude',proof:{providerOutcomeDigest:proof,inflightDrainDigest:proof}};
 const n=[...dispatched.namespaceEvents,step(10,'close',id(7),{outcomeDigest:proof,drainDigest:proof,unusableDigest:null,inventoryDigest:null})];
 const o=[...dispatched.objects[0].events,oe(3,'conclude',{operationId:id(7),requestDigest:req,evidenceDigest:writerClosureReference(c)})];
 assert.equal(review(withEvents(n,o,[c])).linkedOperations,1);reject(withEvents(n,o));reject(withEvents(n,o,[c,c]));
 const altered={...c,proof:{...c.proof,inflightDrainDigest:h('d')}};
 reject(withEvents(n,[...o.slice(0,2),{...(o[2] as Record<string,unknown>),evidenceDigest:writerClosureReference(altered)}],[altered]));
});
test('fence confirmation and unsupported planner commands remain disabled',()=>{
 const n=[...initial,ne(8,'begin-barrier',{barrierId:id(84)})];
 const f={fenceId:id(80),jobId:id(81),actorId:id(82),sessionId:id(83)};
 const o=[oe(1,'begin-fence',f),oe(2,'confirm-fenced',{...f,coverageDigest:proof},2)];
 reject(withEvents(n,o));
 assert.throws(()=>append(empty,review(empty).joinedDigest,a.scope.objectId,{kind:'begin-barrier',barrierId:id(84)},{kind:'begin-fence',...f}));
});

test('part-token issuance stays outstanding and closure requires exact token references',()=>{
 const n=[
  {...root,role:'multipart-transfer'},auth,step(3,'dispatch',id(5)),step(4,'issued',id(5),{outcomeDigest:proof}),
  ne(5,'admit',{recordId:id(7),parentId:id(5),operation:'b2_get_upload_part_url',requestDigest:req,objectId:a.scope.objectId,physicalDigest:a.physicalKeyDigest,sessionDigest:h('e')}),
  step(6,'dispatch',id(7)),step(7,'issued',id(7),{outcomeDigest:proof})
 ];
 const o=[oe(1,'admit',{...oAdmit,operationClass:'upload-token'}),oe(2,'dispatch',oDispatch)];
 assert.equal(review(withEvents(n,o)).outstandingNamespaceRecords,2);
 const c={identityDigest:member(a).identityDigest,operationId:id(7),requestDigest:req,role:'d3-workflow',operationClass:'upload-token',admittedSequence:1,dispatchSequence:2,closureSequence:3,kind:'conclude',proof:{providerOutcomeDigest:proof,inflightDrainDigest:proof,tokenInventoryDigest:proof,tokenUnusableDigest:proof,descendantDrainDigest:proof}};
 const closedN=[...n,step(8,'close',id(7),{outcomeDigest:proof,drainDigest:proof,unusableDigest:proof,inventoryDigest:proof})];
 const closeO=oe(3,'conclude',{operationId:id(7),requestDigest:req,evidenceDigest:writerClosureReference(c)});
 assert.equal(review(withEvents(closedN,[...o,closeO],[c])).outstandingNamespaceRecords,1);
 reject(withEvents([...n,step(8,'close',id(7),{outcomeDigest:proof,drainDigest:proof,unusableDigest:h('d'),inventoryDigest:proof})],[...o,closeO],[c]));
});
test('matching final states do not conceal missing uncertainty history',()=>{
 const c={identityDigest:member(a).identityDigest,operationId:id(7),requestDigest:req,role:'d3-workflow',operationClass:'single-upload',admittedSequence:1,dispatchSequence:2,closureSequence:3,kind:'conclude',proof:{providerOutcomeDigest:proof,inflightDrainDigest:proof}};
 const n=[...dispatched.namespaceEvents,step(10,'uncertain',id(7)),step(11,'close',id(7),{outcomeDigest:proof,drainDigest:proof,unusableDigest:null,inventoryDigest:null})];
 const o=[...dispatched.objects[0].events,oe(3,'conclude',{operationId:id(7),requestDigest:req,evidenceDigest:writerClosureReference(c)})];
 reject(withEvents(n,o,[c]));
});
test('never-dispatched closure references match both journals',()=>{
 const c={identityDigest:member(a).identityDigest,operationId:id(7),requestDigest:req,role:'d3-workflow',operationClass:'single-upload',admittedSequence:1,dispatchSequence:null,closureSequence:2,kind:'never-dispatched',proof:{admissionRevocationDigest:proof,dispatchExclusionDigest:proof}};
 const o=[...admitted.objects[0].events,oe(2,'never-dispatched',{operationId:id(7),requestDigest:req,evidenceDigest:writerClosureReference(c)})];
 const n=[...admitted.namespaceEvents,step(9,'never-dispatched',id(7),{revocationDigest:proof,exclusionDigest:proof})];
 assert.equal(review(withEvents(n,o,[c])).linkedOperations,1);
 reject(withEvents([...admitted.namespaceEvents,step(9,'never-dispatched',id(7),{revocationDigest:h('d'),exclusionDigest:proof})],o,[c]));
});
