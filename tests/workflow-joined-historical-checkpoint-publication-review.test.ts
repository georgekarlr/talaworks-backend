import test from 'node:test';
import assert from 'node:assert/strict';
import {publicationFixture,successorPublicationFixture} from './fixtures/joined-checkpoint-publication-fixture.ts';
import {reviewUnifiedTransactionInventory} from '../src/storage/workflow-unified-transaction-inventory-review.ts';
import {reviewJoinedHistoricalCheckpointPublication as publishJoined} from '../src/storage/workflow-checkpoint-coverage-review.ts';
import {prepareJoinedCheckpointPublicationAttempt} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {checkpointRecordDigest} from '../src/storage/workflow-checkpoint-lifecycle-review.ts';
const h=(x:string)=>x.repeat(64);
test('joined checkpoint candidate derives its digest from full mixed-lane review',()=>{
 const f=publicationFixture(),result=publishJoined(f.input);
 assert.equal(f.derived.joinedDigest,reviewUnifiedTransactionInventory(f.snapshot.inventory).joinedDigest);
 assert.equal(result.candidateRevision,1);assert.equal(result.execution,'disabled');
});
test('valid signature cannot substitute a fabricated joined digest',()=>{
 const f=publicationFixture(),body={...f.body,namespaces:f.body.namespaces.map(m=>({...m,joinedDigest:h('f')}))};
 assert.throws(()=>publishJoined({...f.input,history:[f.signed(body)]}));
});

test('full joined signed candidate prepares exact publication envelope from reviewed snapshot',()=>{
 const f=publicationFixture(),p=prepareJoinedCheckpointPublicationAttempt({review:f.input,attemptId:'10000000-0000-4000-8000-000000000950',snapshotGeneration:1});
 assert.equal(p.prepared.request.candidateDigest,checkpointRecordDigest(f.input.history[0]));
 assert.equal(p.prepared.request.registryHead,f.body.registryHead);
 assert.equal(p.prepared.execution,'disabled');
});

test('signed successor preserves full joined predecessor and extends exact registry and chronology',()=>{
 const f=publicationFixture(),next=successorPublicationFixture(f);
 const p=prepareJoinedCheckpointPublicationAttempt({review:next,attemptId:'10000000-0000-4000-8000-000000000951',snapshotGeneration:2});
 assert.equal(p.prepared.request.expectedCheckpointDigest,checkpointRecordDigest(f.input.history[0]));
 assert.equal(p.prepared.request.candidateRevision,2);
 assert.deepEqual(next.registry.slice(0,f.input.registry.length),f.input.registry);
 assert.equal(next.registry.length,f.input.registry.length+2);
 assert.equal(next.after[0].inventory.commits.length,f.snapshot.inventory.commits.length+1);
 assert.throws(()=>prepareJoinedCheckpointPublicationAttempt({review:{...next,before:[]},attemptId:'10000000-0000-4000-8000-000000000951',snapshotGeneration:2}));
});
