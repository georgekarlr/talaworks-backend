import test from 'node:test';
import assert from 'node:assert/strict';
import {publicationFixture,successorPublicationFixture} from './fixtures/joined-checkpoint-publication-fixture.ts';
import {joinedPublicationSnapshotBytes,prepareJoinedCheckpointPublicationAttempt} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {derivePublicationInventory} from '../src/storage/workflow-publication-inventory-review.ts';
import {reviewAuthenticatedCheckpointTrustPinAdvance as advance,checkpointWitnessSigningMessage} from '../src/storage/workflow-checkpoint-witness-review.ts';
import {syntheticCheckpointWitness} from './fixtures/checkpoint-witness-fixture.ts';
import {createHash,generateKeyPairSync,sign} from 'node:crypto';
import {readArchivedCheckpointWitness,reviewCheckpointWitnessArchive} from '../src/storage/workflow-checkpoint-witness-archive-review.ts';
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
function archived(){
 const f=fixture(),second=f.second();
 const rows=[f.first,second].map(p=>({revision:p.nextPin.checkpoint.expectedRevision,digest:p.nextPin.checkpoint.expectedCheckpointDigest,
 previousDigest:p.expectedPin.checkpoint.expectedCheckpointDigest,proposalDigest:p.proposalDigest,inventoryCount:p.nextPin.inventory.count,
 inventoryHead:p.nextPin.inventory.headDigest,witnessDigest:p.witnessDigest,witnessBytes:p.witnessBytes}));
 const review=(r:unknown=rows,p:unknown=second.nextPin,w:unknown=f.w.witnessPin)=>reviewCheckpointWitnessArchive(w,p,r);
 return {f,second,rows,review};
}
test('historical archive recovers exact signed chain without establishing freshness',()=>{
 const a=archived(),r=a.review();assert.equal(r.revision,2);assert.equal(r.inventoryCount,5);
 assert.equal(r.execution,'disabled');assert.equal(r.freshness,'not-established');assert.deepEqual(r.witnessDigests,a.rows.map(x=>x.witnessDigest));
});
test('historical archive rejects omitted suffix, reordered or duplicate rows',()=>{
 const a=archived();assert.throws(()=>a.review(a.rows.slice(0,1)));assert.throws(()=>a.review([...a.rows].reverse()));assert.throws(()=>a.review([a.rows[0],a.rows[0]]));
});
test('historical archive rejects coherent rehash of noncanonical record and tampered signature',()=>{
 const a=archived(),r=a.rows[0],digest=(s:string)=>createHash('sha256').update(s).digest('hex');
 for(const bytes of [r.witnessBytes+' ',r.witnessBytes.slice(0,-4)+(r.witnessBytes.at(-4)==='a'?'b':'a')+r.witnessBytes.slice(-3)]){
  assert.throws(()=>readArchivedCheckpointWitness(a.f.w.witnessPin,bytes,digest(bytes)));
 }
});
test('historical archive rejects altered row metadata, wrong pin and key',()=>{
 const a=archived();assert.throws(()=>a.review([a.rows[0],{...a.rows[1],inventoryCount:4}]));
 assert.throws(()=>a.review(undefined,{...a.second.nextPin,inventory:{...a.second.nextPin.inventory,headDigest:'f'.repeat(64)}}));
 const key=generateKeyPairSync('ed25519').publicKey.export({format:'der',type:'spki'}).toString('hex');
 assert.throws(()=>a.review(undefined,undefined,{...a.f.w.witnessPin,publicKeySpkiHex:key}));
});
