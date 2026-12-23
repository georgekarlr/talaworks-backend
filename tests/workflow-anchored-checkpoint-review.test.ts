import test from 'node:test';
import assert from 'node:assert/strict';
import {publicationFixture,successorPublicationFixture} from './fixtures/joined-checkpoint-publication-fixture.ts';
import {joinedPublicationSnapshotBytes,prepareJoinedCheckpointPublicationAttempt} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {derivePublicationInventory} from '../src/storage/workflow-publication-inventory-review.ts';
import {reviewAnchoredCheckpointTrustPinAdvance as advance} from '../src/storage/workflow-anchored-checkpoint-review.ts';
type Input=ReturnType<typeof publicationFixture>['input']|ReturnType<typeof successorPublicationFixture>;
function vector(input:Input,n:number,id:number){
 const attempt={attemptId:'10000000-0000-4000-8000-'+String(id).padStart(12,'0'),snapshotGeneration:n};
 const p=prepareJoinedCheckpointPublicationAttempt({review:input,...attempt}).prepared;
 const snapshot={bytes:joinedPublicationSnapshotBytes(input.trust.streamId,input.registry,input.after),digest:p.request.snapshotDigest};
 const row={attemptId:attempt.attemptId,proposalDigest:p.proposalDigest,recordDigest:p.request.candidateDigest,revision:n};
 return {attempt,snapshot,row,receipt:{proposal:JSON.stringify(['checkpoint-publication-attempt-v1',p.request]),canonicalRecord:p.canonicalRecord,evidenceDigest:p.committedEvidenceDigest}};
}
function fixture(){
 const f=publicationFixture(),next=successorPublicationFixture(f),a=vector(f.input,1,950),b=vector(next,2,951),c=vector(next,2,952),stream=f.body.streamId;
 const e=[{kind:'submitted',...a.row},{kind:'committed',...a.row},{kind:'submitted',...b.row},{kind:'submitted',...c.row},{kind:'committed',...b.row}];
 const gen=derivePublicationInventory(stream,[]),one=derivePublicationInventory(stream,e.slice(0,2)),two=derivePublicationInventory(stream,e);
 const pin=(r:typeof gen)=>({count:r.count,headDigest:r.headDigest});
 const read=(r:typeof gen)=>({events:r.events,attempts:r.attempts,records:r.records});
 const initial={checkpoint:f.input.trust,inventory:pin(gen)};
 const first=advance(initial,pin(one),read(one),f.input.history,f.input.now,a.attempt,a.snapshot,null,a.receipt);
 const second=(prior:unknown=first.nextPin,expected:unknown=pin(two),actual:unknown=read(two),v=b)=>advance(prior,expected,actual,next.history,next.now,v.attempt,v.snapshot,a.snapshot,v.receipt);
 return {stream,e,gen,one,two,pin,read,first,second,c};
}
test('anchors exact inventory prefixes atomically with signed checkpoint reference',()=>{
 const f=fixture(),second=f.second();
 assert.equal(f.first.nextPin.inventory.count,2);
 assert.equal(second.nextPin.inventory.count,5);
 assert.equal(second.nextPin.checkpoint.expectedRevision,2);
 assert.equal(second.execution,'disabled');
});
test('rejects stale or altered independent prefix pin',()=>{
 const f=fixture(),p=f.first.nextPin;
 assert.throws(()=>f.second({...p,inventory:f.pin(f.gen)}));
 assert.throws(()=>f.second({...p,inventory:{...p.inventory,headDigest:'f'.repeat(64)}}));
});
test('rejects omission of unresolved competitor under expected commitment',()=>{
 const f=fixture(),short=derivePublicationInventory(f.stream,f.e.filter(e=>e.attemptId!==f.c.row.attemptId));
 assert.throws(()=>f.second(undefined,undefined,f.read(short)));
});
test('rejects alternate committed competitor even with coherent inventory and its own receipt',()=>{
 const f=fixture(),alternate=derivePublicationInventory(f.stream,[...f.e.slice(0,4),{kind:'committed',...f.c.row}]);
 assert.throws(()=>f.second(undefined,f.pin(alternate),f.read(alternate)));
});
