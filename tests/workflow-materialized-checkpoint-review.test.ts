import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {publicationFixture,successorPublicationFixture} from './fixtures/joined-checkpoint-publication-fixture.ts';
import {joinedPublicationSnapshotBytes,prepareJoinedCheckpointPublicationAttempt} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {readJoinedPublicationSnapshot,reviewMaterializedCheckpointTrustPinAdvance as advance} from '../src/storage/workflow-materialized-checkpoint-review.ts';
const digest=(bytes:string)=>createHash('sha256').update(bytes,'utf8').digest('hex');
const material=(bytes:string)=>({bytes,digest:digest(bytes)});
type Input=ReturnType<typeof publicationFixture>['input']|ReturnType<typeof successorPublicationFixture>;
function vector(input:Input,n:number){
 const attempt={attemptId:n===1?'10000000-0000-4000-8000-000000000950':'10000000-0000-4000-8000-000000000951',snapshotGeneration:n};
 const p=prepareJoinedCheckpointPublicationAttempt({review:input,...attempt}).prepared;
 const snapshot=material(joinedPublicationSnapshotBytes(input.trust.streamId,input.registry,input.after));
 assert.equal(snapshot.digest,p.request.snapshotDigest);
 return {attempt,snapshot,readback:{proposal:JSON.stringify(['checkpoint-publication-attempt-v1',p.request]),canonicalRecord:p.canonicalRecord,evidenceDigest:p.committedEvidenceDigest}};
}
test('materialized canonical bytes replay both signed revisions against the independent pin',()=>{
 const f=publicationFixture(),next=successorPublicationFixture(f),a=vector(f.input,1),b=vector(next,2);
 const first=advance(f.input.trust,f.input.history,f.input.now,a.attempt,a.snapshot,null,a.readback);
 assert.deepEqual(first.nextPin,next.trust);
 const second=advance(first.nextPin,next.history,next.now,b.attempt,b.snapshot,a.snapshot,b.readback);
 assert.equal(second.nextPin.expectedRevision,2);
 assert.equal(second.execution,'disabled');
});
test('reject malformed, noncanonical, digest-mismatched and wrong-stream bytes',()=>{
 const f=publicationFixture(),a=vector(f.input,1),stream=f.input.trust.streamId;
 const read=readJoinedPublicationSnapshot(a.snapshot,stream);
 assert.equal(Object.isFrozen(read.registry),true);
 assert.throws(()=>readJoinedPublicationSnapshot({...a.snapshot,digest:'f'.repeat(64)},stream));
 assert.throws(()=>readJoinedPublicationSnapshot(material(a.snapshot.bytes+' '),stream));
 assert.throws(()=>readJoinedPublicationSnapshot(material('["joined-publication-snapshot-v1",{"after":[],"registry":[],"streamId":"'+stream+'","extra":1}]'),stream));
 assert.throws(()=>readJoinedPublicationSnapshot(a.snapshot,'10000000-0000-4000-8000-000000000901'));
 assert.throws(()=>readJoinedPublicationSnapshot(material('not json'),stream));
});
test('reject missing or swapped predecessor and coherent replacement materialization',()=>{
 const f=publicationFixture(),next=successorPublicationFixture(f),a=vector(f.input,1),b=vector(next,2);
 assert.throws(()=>advance(next.trust,next.history,next.now,b.attempt,b.snapshot,null,b.readback));
 assert.throws(()=>advance(next.trust,next.history,next.now,b.attempt,b.snapshot,b.snapshot,b.readback));
 assert.throws(()=>advance(next.trust,next.history,next.now,b.attempt,a.snapshot,a.snapshot,b.readback));
 const decoded=JSON.parse(a.snapshot.bytes);
 decoded[1].registry[0].ordinal=999;
 const bad=material(joinedPublicationSnapshotBytes(f.input.trust.streamId,decoded[1].registry,decoded[1].after));
 assert.throws(()=>advance(next.trust,next.history,next.now,b.attempt,b.snapshot,bad,b.readback));
 assert.throws(()=>advance(f.input.trust,f.input.history,f.input.now,a.attempt,bad,null,a.readback));
});
test('unknown attempt evidence cannot advance even with exact snapshot bytes',()=>{
 const f=publicationFixture(),a=vector(f.input,1);
 assert.throws(()=>advance(f.input.trust,f.input.history,f.input.now,a.attempt,a.snapshot,null,{...a.readback,evidenceDigest:'unknown'}));
});

test('materialized fixture rejects coherent nonconsecutive generation even with exact receipt',()=>{
 const f=publicationFixture(),a=vector(f.input,1),attempt={...a.attempt,snapshotGeneration:7};
 const p=prepareJoinedCheckpointPublicationAttempt({review:f.input,...attempt}).prepared;
 const receipt={proposal:JSON.stringify(['checkpoint-publication-attempt-v1',p.request]),canonicalRecord:p.canonicalRecord,evidenceDigest:p.committedEvidenceDigest};
 assert.throws(()=>advance(f.input.trust,f.input.history,f.input.now,attempt,a.snapshot,null,receipt),/MATERIALIZED_CHECKPOINT_SNAPSHOT_INVALID/);
});
