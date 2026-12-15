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
import {derivePublicationRestoreSeal,reviewPublicationRestore} from '../src/storage/workflow-publication-restore-review.ts';
import {reviewRecoveryCustody,reviewCustodiedPublicationRestore,recoveryCustodyRecordDigest} from '../src/storage/workflow-recovery-custody-review.ts';
import {issueDisposableRecoveryCustody} from '../scripts/disposable-recovery-custody-fixture.ts';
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
function restore(){
 const e=evidence(),w=e.a.f.w.witnessPin,p=e.a.second.nextPin,r=e.a.rows;
 const s=derivePublicationRestoreSeal(w,p,r,e.rows);
 const review=(seal:unknown=s.seal,witness:unknown=w,pin:unknown=p,rows:unknown=r,archives:unknown=e.rows)=>reviewPublicationRestore(seal,witness,pin,rows,archives);
 return {e,w,p,r,s,review};
}
test('current full restore matches retained seal and stays inactive',()=>{
 const f=restore(),r=f.review();
 assert.equal(r.revision,2);assert.equal(r.inventoryCount,5);assert.equal(r.unresolved,1);assert.equal(r.execution,'disabled');assert.equal(r.freshness,'not-established');
 assert.equal(r.seal,f.s.seal);
});
test('internally valid older restore cannot match retained current seal',()=>{
 const f=restore(),pin=f.e.a.f.first.nextPin,rows=f.r.slice(0,1),evidence=f.e.rows.slice(0,1);
 const old=derivePublicationRestoreSeal(f.w,pin,rows,evidence);assert.equal(old.revision,1);assert.notEqual(old.seal,f.s.seal);
 assert.throws(()=>f.review(undefined,undefined,pin,rows,evidence),/PUBLICATION_RESTORE_INVALID/);
});
test('missing evidence and wrong expected seal fail closed',()=>{
 const f=restore();assert.throws(()=>f.review(undefined,undefined,undefined,undefined,f.e.rows.slice(0,1)));
 assert.throws(()=>f.review('f'.repeat(64)),/PUBLICATION_RESTORE_INVALID/);assert.throws(()=>f.review(null),/PUBLICATION_RESTORE_INVALID/);
});
test('semantically valid archive reordering still fails exact retained seal',()=>{
 const f=restore(),b=f.e.bodies[1],changed=f.e.row({...b,attempts:[...b.attempts].reverse()},1);
 const evidence=[f.e.rows[0],changed],repacked=derivePublicationRestoreSeal(f.w,f.p,f.r,evidence);
 assert.equal(repacked.revision,2);assert.notEqual(repacked.seal,f.s.seal);
 assert.throws(()=>f.review(undefined,undefined,undefined,undefined,evidence),/PUBLICATION_RESTORE_INVALID/);
});

function custody(){
 const f=restore(),oldPin=f.e.a.f.first.nextPin,oldRows=f.r.slice(0,1),oldEvidence=f.e.rows.slice(0,1);
 const old=derivePublicationRestoreSeal(f.w,oldPin,oldRows,oldEvidence);
 const c=issueDisposableRecoveryCustody(f.p.checkpoint.streamId,[old.seal,f.s.seal]);
 return {f,c,oldPin,oldRows,oldEvidence};
}
test('signed custody chain accepts exact current restore but never grants execution',()=>{
 const {f,c}=custody(),r=reviewCustodiedPublicationRestore(c.pin,c.records,f.w,f.p,f.r,f.e.rows);
 assert.equal(r.revision,2);assert.equal(r.execution,'disabled');assert.equal(r.freshness,'not-established');
 assert.equal(r.custodyReceiptDigest,c.pin.expectedDigest);
});
test('valid older signed custody prefix is rejected under independently retained latest pin',()=>{
 const {c}=custody(),prefix=c.records.slice(0,1);
 assert.equal(reviewRecoveryCustody({...c.pin,expectedRevision:1,expectedDigest:recoveryCustodyRecordDigest(prefix[0])},prefix).revision,1);
 assert.throws(()=>reviewRecoveryCustody(c.pin,prefix),/RECOVERY_CUSTODY_INVALID/);
});
test('custody rejects stale database and substituted key or signed receipt',()=>{
 const {f,c,oldPin,oldRows,oldEvidence}=custody();
 assert.throws(()=>reviewCustodiedPublicationRestore(c.pin,c.records,f.w,oldPin,oldRows,oldEvidence),/RECOVERY_CUSTODY_INVALID/);
 const other=issueDisposableRecoveryCustody(c.pin.streamId,c.records.map(r=>r.body.seal));
 assert.throws(()=>reviewRecoveryCustody(c.pin,other.records),/RECOVERY_CUSTODY_INVALID/);
 const second=c.records[1],altered={...second,body:{...second.body,seal:'f'.repeat(64)}};
 assert.throws(()=>reviewRecoveryCustody({...c.pin,expectedDigest:recoveryCustodyRecordDigest(altered)},[c.records[0],altered]),/RECOVERY_CUSTODY_INVALID/);
});
test('custody rejects reorder, wrong head and cross-stream references',()=>{
 const {c}=custody();
 assert.throws(()=>reviewRecoveryCustody(c.pin,[...c.records].reverse()),/RECOVERY_CUSTODY_INVALID/);
 assert.throws(()=>reviewRecoveryCustody({...c.pin,expectedDigest:'f'.repeat(64)},c.records),/RECOVERY_CUSTODY_INVALID/);
 assert.throws(()=>reviewRecoveryCustody({...c.pin,streamId:'10000000-0000-4000-8000-000000000999'},c.records),/RECOVERY_CUSTODY_INVALID/);
});

test('restore seal rejects getter-backed evidence rather than sealing a second read',()=>{
 const f=restore(),a=[...f.e.rows];let invoked=false;
 Object.defineProperty(a,'0',{enumerable:true,get(){invoked=true;return f.e.rows[0];}});
 assert.throws(()=>derivePublicationRestoreSeal(f.w,f.p,f.r,a),/PUBLICATION_ARCHIVE_INVALID/);
 assert.equal(invoked,false);
});
