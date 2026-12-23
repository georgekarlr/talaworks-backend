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
function custody(){
 const f=restore(),oldPin=f.e.a.f.first.nextPin,oldRows=f.r.slice(0,1),oldEvidence=f.e.rows.slice(0,1);
 const old=derivePublicationRestoreSeal(f.w,oldPin,oldRows,oldEvidence);
 const c=issueDisposableRecoveryCustody(f.p.checkpoint.streamId,[old.seal,f.s.seal]);
 return {f,c,oldPin,oldRows,oldEvidence};
}

import {operationalCustodyPolicyVersion,operationalCustodyPolicyDigest,operationalCustodyRequirements,reviewOperationalCustodyPolicy} from '../src/storage/workflow-operational-custody-policy.ts';
import {recoveryAssessmentSigningMessage,reviewIndependentRecoveryAcceptance} from '../src/storage/workflow-independent-recovery-acceptance-review.ts';
function independent(){
 const {f,c}=custody(),now=1800000005000;
 const policy={policyVersion:operationalCustodyPolicyVersion,policyDigest:operationalCustodyPolicyDigest,streamId:f.p.checkpoint.streamId,
  evidence:operationalCustodyRequirements.map((r,i)=>({controlId:r.controlId,classification:'external-claimed',referenceDigest:(i+1).toString(16).padStart(64,'0')}))};
 const report=reviewOperationalCustodyPolicy(policy);
 const reviewers=(['security-reviewer','recovery-reviewer'] as const).map((role,i)=>{
  const {privateKey,publicKey}=generateKeyPairSync('ed25519');
  const pin={reviewerId:'10000000-0000-4000-8000-00000000090'+(5+i),role,publicKeySpkiHex:publicKey.export({format:'der',type:'spki'}).toString('hex')};
  const body={reviewerId:pin.reviewerId,role,streamId:policy.streamId,policyDigest:report.policyDigest,reportDigest:report.reportDigest,
   revision:f.p.checkpoint.expectedRevision,recoverySeal:f.s.seal,custodyReceiptDigest:c.pin.expectedDigest,decision:'reviewed-reference',issuedAt:now-100,expiresAt:now+1000};
  const signed=(b:typeof body)=>({body:b,signature:sign(null,Buffer.from(recoveryAssessmentSigningMessage(b),'utf8'),privateKey).toString('hex')});
  return {pin,body,signed,assessment:signed(body)};
 });
 const pins=reviewers.map(r=>r.pin),assessments=reviewers.map(r=>r.assessment);
 const review=(p:unknown=policy,keys:unknown=pins,records:unknown=assessments,clock:unknown=now,archive:unknown=f.e.rows)=>reviewIndependentRecoveryAcceptance(p,keys,records,clock,c.pin,c.records,f.w,f.p,f.r,archive);
 return {f,c,now,policy,reviewers,pins,assessments,review};
}
test('two valid scoped assessments remain reference-only and never accept controls',()=>{
 const a=independent(),r=a.review();
 assert.equal(r.referenceCoverage,true);assert.equal(r.status,'operational-recovery-no-go');assert.equal(r.execution,'disabled');assert.equal(r.acceptedControlCount,0);assert.equal(r.freshness,'not-established');assert.equal(r.unresolved,1);assert.equal(r.blockers.length,11);
 assert.equal(r.reportDigest,a.review(undefined,[...a.pins].reverse(),[...a.assessments].reverse()).reportDigest);
});
test('missing reviewer and authenticated hold remain explicit blockers',()=>{
 const a=independent(),r=a.review(undefined,undefined,a.assessments.slice(0,1));
 assert.equal(r.referenceCoverage,false);assert.ok(r.blockers.includes('recovery-reviewer'));
 const b=a.reviewers[1],held=a.review(undefined,undefined,[a.assessments[0],b.signed({...b.body,decision:'hold'})]);
 assert.equal(held.referenceCoverage,false);assert.equal(held.reviews[1].state,'hold');assert.equal(held.execution,'disabled');
});
test('rejects duplicate reviewer roles, reused identities and custody keys',()=>{
 const a=independent(),p=a.pins;
 for(const pins of [[p[0],p[0]],[p[0],{...p[1],reviewerId:p[0].reviewerId}],[p[0],{...p[1],publicKeySpkiHex:p[0].publicKeySpkiHex}],[p[0],{...p[1],publicKeySpkiHex:a.c.pin.publicKeySpkiHex}],[p[0],{...p[1],reviewerId:a.f.w.witnessId}]]){
  assert.throws(()=>a.review(undefined,pins),/RECOVERY_ACCEPTANCE_REVIEW_INVALID/);
 }
});
test('rejects replay across policy revisions, stream or recovery seal even when signed',()=>{
 const a=independent(),r=a.reviewers[1];
 for(const patch of [{reportDigest:'f'.repeat(64)},{policyDigest:'f'.repeat(64)},{streamId:'10000000-0000-4000-8000-000000000999'},{revision:1},{recoverySeal:'f'.repeat(64)},{custodyReceiptDigest:'f'.repeat(64)}]){
  assert.throws(()=>a.review(undefined,undefined,[a.assessments[0],r.signed({...r.body,...patch})]),/RECOVERY_ACCEPTANCE_REVIEW_INVALID/);
 }
 assert.throws(()=>a.review({...a.policy,evidence:a.policy.evidence.slice(1)}),/RECOVERY_ACCEPTANCE_REVIEW_INVALID/);
});
test('rejects expired, future, duplicate and forged assessments',()=>{
 const a=independent(),r=a.reviewers[0];
 assert.throws(()=>a.review(undefined,undefined,undefined,a.now+1000),/RECOVERY_ACCEPTANCE_REVIEW_INVALID/);
 assert.throws(()=>a.review(undefined,undefined,undefined,a.now-101),/RECOVERY_ACCEPTANCE_REVIEW_INVALID/);
 assert.throws(()=>a.review(undefined,undefined,[a.assessments[0],a.assessments[0]]),/RECOVERY_ACCEPTANCE_REVIEW_INVALID/);
 const sig=r.assessment.signature;
 assert.throws(()=>a.review(undefined,undefined,[{...r.assessment,signature:(sig[0]==='a'?'b':'a')+sig.slice(1)},a.assessments[1]]),/RECOVERY_ACCEPTANCE_REVIEW_INVALID/);
});
test('authenticated assessments cannot replace full publication evidence replay',()=>{
 const a=independent();assert.throws(()=>a.review(undefined,undefined,undefined,undefined,a.f.e.rows.slice(0,1)));
});
