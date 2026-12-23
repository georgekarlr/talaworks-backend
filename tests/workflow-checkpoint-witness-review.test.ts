import test from 'node:test';
import assert from 'node:assert/strict';
import {publicationFixture,successorPublicationFixture} from './fixtures/joined-checkpoint-publication-fixture.ts';
import {joinedPublicationSnapshotBytes,prepareJoinedCheckpointPublicationAttempt} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {derivePublicationInventory} from '../src/storage/workflow-publication-inventory-review.ts';
import {reviewAuthenticatedCheckpointTrustPinAdvance as advance,checkpointWitnessSigningMessage} from '../src/storage/workflow-checkpoint-witness-review.ts';
import {syntheticCheckpointWitness} from './fixtures/checkpoint-witness-fixture.ts';
import {generateKeyPairSync,sign} from 'node:crypto';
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
 const w=syntheticCheckpointWitness(f.input,next);
 const first=advance(w.witnessPin,w.attestations[0],initial,read(one),f.input.history,f.input.now,a.attempt,a.snapshot,null,a.receipt);
 const second=(witness:unknown=w.witnessPin,attestation:unknown=w.attestations[1],prior:unknown=first.nextPin,actual:unknown=read(two),clock=next.now,v=b)=>advance(witness,attestation,prior,actual,next.history,clock,v.attempt,v.snapshot,a.snapshot,v.receipt);
 return {stream,e,gen,one,two,pin,read,first,second,c,w,next,a,b};
}
test('authenticated witness binds both revisions and yields only inactive references',()=>{
 const f=fixture(),r=f.second();
 assert.equal(r.nextPin.checkpoint.expectedRevision,2);assert.equal(r.nextPin.inventory.count,5);
 assert.match(r.witnessDigest,/^[a-f0-9]{64}$/);assert.notEqual(r.witnessDigest,f.first.witnessDigest);
 assert.equal(r.execution,'disabled');
});
test('rejects wrong pinned key, wrong identity and altered signature or commitment',()=>{
 const f=fixture(),a=f.w.attestations[1],other=generateKeyPairSync('ed25519').publicKey.export({format:'der',type:'spki'}).toString('hex');
 assert.throws(()=>f.second({...f.w.witnessPin,publicKeySpkiHex:other}));
 assert.throws(()=>f.second({...f.w.witnessPin,witnessId:f.next.trust.issuerId}));
 assert.throws(()=>f.second(undefined,{...a,signature:(a.signature[0]==='a'?'b':'a')+a.signature.slice(1)}));
 assert.throws(()=>f.second(undefined,{...a,body:{...a.body,nextInventoryHead:'f'.repeat(64)}}));
});
test('rejects expired, future and replayed witness',()=>{
 const f=fixture(),a=f.w.attestations[1];
 assert.throws(()=>f.second(undefined,undefined,undefined,undefined,a.body.expiresAt));
 assert.throws(()=>f.second(undefined,undefined,undefined,undefined,a.body.issuedAt-1));
 assert.throws(()=>f.second(undefined,f.w.attestations[0]));
});
test('rejects a coherently omitted competitor and alternate winning proposal',()=>{
 const f=fixture(),short=derivePublicationInventory(f.stream,f.e.filter(e=>e.attemptId!==f.c.row.attemptId));
 assert.throws(()=>f.second(undefined,undefined,undefined,f.read(short)));
 const alternate=derivePublicationInventory(f.stream,[...f.e.slice(0,4),{kind:'committed',...f.c.row}]);
 assert.throws(()=>f.second(undefined,undefined,undefined,f.read(alternate),undefined,f.c));
});
test('rejects valid signature over different previous materialization',()=>{
 const f=fixture(),{privateKey,publicKey}=generateKeyPairSync('ed25519'),a=f.w.attestations[1];
 const body={...a.body,previousSnapshotDigest:'f'.repeat(64)};
 const signature=sign(null,Buffer.from(checkpointWitnessSigningMessage(body)),privateKey).toString('hex');
 assert.throws(()=>f.second({...f.w.witnessPin,publicKeySpkiHex:publicKey.export({format:'der',type:'spki'}).toString('hex')},{body,signature}));
});
