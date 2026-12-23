import test from 'node:test';
import assert from 'node:assert/strict';
import {publicationFixture,successorPublicationFixture} from './fixtures/joined-checkpoint-publication-fixture.ts';
import {prepareJoinedCheckpointPublicationAttempt} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {reviewCheckpointTrustPinAdvance as advance} from '../src/storage/workflow-checkpoint-trust-pin-review.ts';

const first={attemptId:'10000000-0000-4000-8000-000000000950',snapshotGeneration:1};
const second={attemptId:'10000000-0000-4000-8000-000000000951',snapshotGeneration:2};
const competitor={...second,attemptId:'10000000-0000-4000-8000-000000000952'};
type Input=ReturnType<typeof publicationFixture>['input']|ReturnType<typeof successorPublicationFixture>;
function inputs(input:Input,attempt:typeof first){
 const {trust,...candidate}=input;
 const p=prepareJoinedCheckpointPublicationAttempt({review:input,...attempt}).prepared;
 return {trust,candidate,readback:{proposal:JSON.stringify(['checkpoint-publication-attempt-v1',p.request]),
  canonicalRecord:p.canonicalRecord,evidenceDigest:p.committedEvidenceDigest}};
}
test('independent genesis pin advances one signed revision, then the exact successor',()=>{
 const f=publicationFixture(),a=inputs(f.input,first),next=inputs(successorPublicationFixture(f),second);
 const one=advance(a.trust,a.candidate,first,a.readback);
 assert.deepEqual(one.expectedPin,a.trust);
 assert.deepEqual(one.nextPin,next.trust);
 assert.equal(one.status,'pin-advance-reference-only');
 assert.equal(one.execution,'disabled');
 const two=advance(one.nextPin,next.candidate,second,next.readback);
 assert.equal(two.nextPin.expectedRevision,2);
 assert.equal(two.nextPin.expectedCheckpointDigest,prepareJoinedCheckpointPublicationAttempt({review:successorPublicationFixture(f),...second}).prepared.request.candidateDigest);
 assert.equal(Object.isFrozen(two.nextPin),true);
});
test('stale, skipped and rollback pins cannot advance',()=>{
 const f=publicationFixture(),a=inputs(f.input,first),b=inputs(successorPublicationFixture(f),second);
 const one=advance(a.trust,a.candidate,first,a.readback),two=advance(one.nextPin,b.candidate,second,b.readback);
 assert.throws(()=>advance(a.trust,b.candidate,second,b.readback));
 assert.throws(()=>advance(one.nextPin,a.candidate,first,a.readback));
 assert.throws(()=>advance(two.nextPin,b.candidate,second,b.readback));
 assert.throws(()=>advance({...one.nextPin,expectedCheckpointDigest:'f'.repeat(64)},b.candidate,second,b.readback));
});
test('unknown, mixed attempt, changed bytes and injected trust cannot advance',()=>{
 const f=publicationFixture(),next=successorPublicationFixture(f),b=inputs(next,second),other=inputs(next,competitor);
 assert.throws(()=>advance(b.trust,b.candidate,second,{...b.readback,evidenceDigest:null}));
 assert.throws(()=>advance(b.trust,b.candidate,second,{...b.readback,evidenceDigest:other.readback.evidenceDigest}));
 assert.throws(()=>advance(b.trust,b.candidate,second,other.readback));
 assert.throws(()=>advance(b.trust,b.candidate,second,{...b.readback,canonicalRecord:b.readback.canonicalRecord+' '}));
 assert.throws(()=>advance(b.trust,b.candidate,second,{...b.readback,proposal:b.readback.proposal+' '}));
 assert.throws(()=>advance(b.trust,{...b.candidate,trust:b.trust},second,b.readback));
});
test('untrusted getters are not invoked and wrong issuer key is rejected',()=>{
 const f=publicationFixture(),a=inputs(f.input,first),other=publicationFixture();
 let invoked=false;
 const read={...a.readback,get evidenceDigest(){invoked=true;return a.readback.evidenceDigest;}};
 assert.throws(()=>advance(a.trust,a.candidate,first,read));
 assert.equal(invoked,false);
 assert.throws(()=>advance({...a.trust,publicKeySpkiHex:other.input.trust.publicKeySpkiHex},a.candidate,first,a.readback));
});
