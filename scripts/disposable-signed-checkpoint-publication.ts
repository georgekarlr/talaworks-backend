// Test-only full signed manifest preparation and readback; no real signer or DB access.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {publicationFixture} from '../tests/fixtures/joined-checkpoint-publication-fixture.ts';
import {prepareJoinedCheckpointPublicationAttempt} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {reviewCheckpointPublicationRecovery} from '../src/storage/workflow-checkpoint-publication-attempt-review.ts';
import {checkpointRecordDigest,checkpointSigningMessage} from '../src/storage/workflow-checkpoint-lifecycle-review.ts';
const attemptId='10000000-0000-4000-8000-000000000950';
const sha=(v:string)=>createHash('sha256').update(v,'utf8').digest('hex');
const hex=(v:string)=>Buffer.from(v,'utf8').toString('hex');
function prepare(path:string){
 const f=publicationFixture(),input=f.input;
 const p=prepareJoinedCheckpointPublicationAttempt({review:input,attemptId,snapshotGeneration:1});
 const proposal=JSON.stringify(['checkpoint-publication-attempt-v1',p.prepared.request]),r=p.prepared.request;
 assert.equal(sha(proposal),p.prepared.proposalDigest);
 assert.equal(sha(p.prepared.canonicalRecord),r.candidateDigest);
 // Separate public trust and complete synthetic joined input retained for
 // readback. No private key is serialized, and no signer persists.
 writeFileSync(path,JSON.stringify(input),{mode:0o600,flag:'wx'});
 console.log([r.attemptId,r.streamId,r.issuerId,input.trust.publicKeySpkiHex,r.expectedCheckpointDigest,r.registryCount,r.registryHead,r.snapshotDigest,r.issuedAt,r.expiresAt,input.now,hex(proposal),hex(p.prepared.canonicalRecord),p.prepared.proposalDigest,r.candidateDigest].join('|'));
}
function recover(path:string,proposalHex:string,recordHex:string,evidence:string){
 const original=JSON.parse(readFileSync(path,'utf8')) as ReturnType<typeof publicationFixture>['input'];
 const expected=prepareJoinedCheckpointPublicationAttempt({review:original,attemptId,snapshotGeneration:1});
 assert.match(proposalHex,/^(?:[a-f0-9]{2})+$/);assert.match(recordHex,/^(?:[a-f0-9]{2})+$/);
 const proposal=Buffer.from(proposalHex,'hex').toString('utf8'),record=Buffer.from(recordHex,'hex').toString('utf8');
 assert.equal(proposal,JSON.stringify(['checkpoint-publication-attempt-v1',expected.prepared.request]));
 assert.equal(record,expected.prepared.canonicalRecord);
 const [domain,message,signature]=JSON.parse(record);
 assert.equal(domain,'checkpoint-record-v1');
 const [signingDomain,body]=JSON.parse(message);
 assert.equal(signingDomain,'checkpoint-signing-v1');assert.equal(message,checkpointSigningMessage(body));
 const actual={body,signature};
 assert.equal(checkpointRecordDigest(actual),expected.prepared.request.candidateDigest);
 // Verify actual persisted signature and full joined manifest against the
 // independent fixture genesis pin and snapshot, not against a DB-supplied key.
 const p=prepareJoinedCheckpointPublicationAttempt({review:{...original,history:[actual]},attemptId,snapshotGeneration:1});
 assert.equal(p.prepared.canonicalRecord,record);
 const proposalDigest=p.prepared.proposalDigest;
 assert.match(evidence,/^[a-f0-9]{64}$/);
 const result=reviewCheckpointPublicationRecovery(p.envelope,[
  {kind:'submitted',proposalDigest,result:null},{kind:'response',proposalDigest,result:null},
  {kind:'reconciliation',proposalDigest,result:{attemptId,proposalDigest,kind:'committed',recordId:attemptId,evidenceDigest:evidence}}
 ]);
 assert.equal(result.status,'committed-reference');assert.equal(result.execution,'disabled');
 // A coherently parsed but modified signature must fail the real verifier.
 const bad={body,signature:(signature[0]==='a'?'b':'a')+signature.slice(1)};
 assert.throws(()=>prepareJoinedCheckpointPublicationAttempt({review:{...original,history:[bad]},attemptId,snapshotGeneration:1}));
 console.log('committed-reference');
}
function main(args:readonly string[]){
 if(args[0]==='prepare'&&args.length===2)prepare(args[1]);
 else if(args[0]==='recover'&&args.length===5)recover(args[1],args[2],args[3],args[4]);
 else throw Error('INVALID_SIGNED_FIXTURE_ARGUMENTS');
}
main(process.argv.slice(2));
