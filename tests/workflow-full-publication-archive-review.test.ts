import test from 'node:test';
import assert from 'node:assert/strict';
import {publicationFixture,successorPublicationFixture} from './fixtures/joined-checkpoint-publication-fixture.ts';
import {joinedPublicationSnapshotBytes,prepareJoinedCheckpointPublicationAttempt} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {derivePublicationInventory} from '../src/storage/workflow-publication-inventory-review.ts';
import {reviewAuthenticatedCheckpointTrustPinAdvance as advance,checkpointWitnessSigningMessage} from '../src/storage/workflow-checkpoint-witness-review.ts';
import {syntheticCheckpointWitness} from './fixtures/checkpoint-witness-fixture.ts';
import {createHash,generateKeyPairSync,sign} from 'node:crypto';
import {readArchivedCheckpointWitness,reviewCheckpointWitnessArchive} from '../src/storage/workflow-checkpoint-witness-archive-review.ts';
import {publicationArchiveBytes,reviewFullPublicationArchive} from '../src/storage/workflow-full-publication-archive-review.ts';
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
const sha=(v:string)=>createHash('sha256').update(v,'utf8').digest('hex');
function evidence(){
 const a=archived(),f=a.f;
 const payload=(v:typeof f.a,committed:boolean)=>({attemptId:v.attempt.attemptId,...v.receipt,evidenceDigest:committed?v.receipt.evidenceDigest:'unknown'});
 const bodies=[{snapshot:f.a.snapshot,inventory:f.read(f.one),attempts:[payload(f.a,true)]},{snapshot:f.b.snapshot,inventory:f.read(f.two),attempts:[payload(f.b,true),payload(f.c,false)]}];
 const row=(b:unknown,i:number)=>{const bytes=publicationArchiveBytes(b);return {revision:i+1,digest:sha(bytes),bytes};};
 const rows=bodies.map(row);
 const review=(r:unknown=rows,p:unknown=a.second.nextPin)=>reviewFullPublicationArchive(f.w.witnessPin,p,a.rows,r);
 return {a,bodies,rows,row,review};
}
test('full archive replays both signed checkpoints and unresolved competitor without freshness',()=>{
 const e=evidence(),r=e.review();assert.equal(r.revision,2);assert.equal(r.inventoryCount,5);assert.equal(r.unresolved,1);assert.equal(r.execution,'disabled');assert.equal(r.freshness,'not-established');
});
test('full archive rejects missing and swapped materializations',()=>{
 const e=evidence();assert.throws(()=>e.review(e.rows.slice(0,1)));
 assert.throws(()=>e.review([e.rows[0],e.row({...e.bodies[1],snapshot:e.bodies[0].snapshot},1)]));
});
test('full archive rejects coherent rehash of omitted or altered competitor',()=>{
 const e=evidence(),b=e.bodies[1];assert.throws(()=>e.review([e.rows[0],e.row({...b,attempts:b.attempts.slice(0,1)},1)]));
 assert.throws(()=>e.review([e.rows[0],e.row({...b,attempts:[b.attempts[0],{...b.attempts[1],evidenceDigest:'a'.repeat(64)}]},1)]));
});
test('full archive rejects modified committed receipt and canonical bytes',()=>{
 const e=evidence(),b=e.bodies[0];assert.throws(()=>e.review([e.row({...b,attempts:[{...b.attempts[0],evidenceDigest:'a'.repeat(64)}]},0),e.rows[1]]));
 const bytes=e.rows[0].bytes+' ';assert.throws(()=>e.review([{...e.rows[0],bytes,digest:sha(bytes)},e.rows[1]]));
});

test('archive pack rejects accessor, sparse and overridden attempt arrays without invoking getters',()=>{
 const e=evidence(),b=e.bodies[0];let invoked=false;
 const a=[...b.attempts];
 Object.defineProperty(a,'0',{enumerable:true,get(){invoked=true;return b.attempts[0];}});
 assert.throws(()=>publicationArchiveBytes({...b,attempts:a}),/PUBLICATION_ARCHIVE_INVALID/);
 assert.equal(invoked,false);
 assert.throws(()=>publicationArchiveBytes({...b,attempts:Array(1)}),/PUBLICATION_ARCHIVE_INVALID/);
 assert.throws(()=>publicationArchiveBytes({...b,attempts:Object.assign([...b.attempts],{map(){invoked=true;return [];}})}),/PUBLICATION_ARCHIVE_INVALID/);
 assert.equal(invoked,false);
});
test('archive pack rejects aggregate oversized payload before serialization',()=>{
 const e=evidence(),b=e.bodies[0],p=b.attempts[0];
 const attempts=Array.from({length:64},()=>({...p,proposal:'x'.repeat(262144),canonicalRecord:'y'.repeat(262144)}));
 assert.throws(()=>publicationArchiveBytes({...b,attempts}),/PUBLICATION_ARCHIVE_INVALID/);
});
test('full archive rejects accessor and sparse evidence arrays before replay',()=>{
 const e=evidence();let invoked=false;const a=[...e.rows];
 Object.defineProperty(a,'0',{enumerable:true,get(){invoked=true;return e.rows[0];}});
 assert.throws(()=>e.review(a),/PUBLICATION_ARCHIVE_INVALID/);assert.equal(invoked,false);
 assert.throws(()=>e.review(Array(2)),/PUBLICATION_ARCHIVE_INVALID/);
});
