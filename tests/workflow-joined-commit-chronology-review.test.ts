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
import {reviewJoinedCommitChronology} from '../src/storage/workflow-joined-commit-chronology-review.ts';
function transcript(j:Parameters<typeof review>[0]){
 let previousDigest=chronologyGenesis(ns,1,j.members);
 const commits=j.namespaceEvents.map((namespaceEvent,i)=>{
  const objectEvent=i===7?j.objects[0].events[0]:i===8?j.objects[0].events[1]:null;
  const c={commitId:id(100+i),ordinal:i+1,previousDigest,namespaceEvent,objectId:objectEvent===null?null:a.scope.objectId,objectEvent};
  previousDigest=chronologyCommitDigest(c);return c;
 });
 return {commits,checkpoint:{commitCount:commits.length,headDigest:previousDigest}};
}
test('joined replay composes with exact shared chronology and empty member',()=>{
 const t=transcript(dispatched);
 const r=reviewJoinedCommitChronology(dispatched,1,t.commits,t.checkpoint);
 assert.equal(r.joinedDigest,review(dispatched).joinedDigest);assert.equal(r.chronology.paired,2);assert.equal(r.execution,'disabled');
 assert.throws(()=>reviewJoinedCommitChronology(dispatched,2,t.commits,t.checkpoint));
});
test('structurally valid joined replay alone cannot substitute a commit transcript',()=>{
 const t=transcript(dispatched);
 assert.throws(()=>reviewJoinedCommitChronology(admitted,1,t.commits,t.checkpoint));
 assert.throws(()=>reviewJoinedCommitChronology(dispatched,1,t.commits.slice(0,-1),t.checkpoint));
});
