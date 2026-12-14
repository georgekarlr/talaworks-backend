// Test-only full signed manifest preparation and readback; no real signer or DB access.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {publicationFixture,successorPublicationFixture} from '../tests/fixtures/joined-checkpoint-publication-fixture.ts';
import {prepareJoinedCheckpointPublicationAttempt,joinedPublicationSnapshotBytes} from '../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {reviewAuthenticatedCheckpointTrustPinAdvance} from '../src/storage/workflow-checkpoint-witness-review.ts';
import {syntheticCheckpointWitness} from '../tests/fixtures/checkpoint-witness-fixture.ts';
import {reviewAnchoredCheckpointTrustPinAdvance} from '../src/storage/workflow-anchored-checkpoint-review.ts';
import {derivePublicationInventory} from '../src/storage/workflow-publication-inventory-review.ts';
import {reviewMaterializedCheckpointTrustPinAdvance} from '../src/storage/workflow-materialized-checkpoint-review.ts';
import {reviewCheckpointPublicationRecovery} from '../src/storage/workflow-checkpoint-publication-attempt-review.ts';
import {checkpointRecordDigest,checkpointSigningMessage} from '../src/storage/workflow-checkpoint-lifecycle-review.ts';
import {reviewCheckpointTrustPinAdvance} from '../src/storage/workflow-checkpoint-trust-pin-review.ts';
const firstAttemptId='10000000-0000-4000-8000-000000000950';
const validAttempt=(n:string)=>['10000000-0000-4000-8000-000000000950','10000000-0000-4000-8000-000000000951','10000000-0000-4000-8000-000000000952'].includes(n);
type ReviewInput=ReturnType<typeof publicationFixture>['input']|ReturnType<typeof successorPublicationFixture>;
const sha=(v:string)=>createHash('sha256').update(v,'utf8').digest('hex');
const hex=(v:string)=>Buffer.from(v,'utf8').toString('hex');
function emit(input:ReviewInput,attemptId:string,snapshotGeneration:number){
 assert.ok(validAttempt(attemptId));
 const p=prepareJoinedCheckpointPublicationAttempt({review:input,attemptId,snapshotGeneration});
 const proposal=JSON.stringify(['checkpoint-publication-attempt-v1',p.prepared.request]),r=p.prepared.request;
 assert.equal(sha(proposal),p.prepared.proposalDigest);
 assert.equal(sha(p.prepared.canonicalRecord),r.candidateDigest);
 // Separate public trust and complete synthetic joined input retained for
 // readback. No private key is serialized, and no signer persists.
 console.log([r.attemptId,r.streamId,r.issuerId,input.trust.publicKeySpkiHex,r.expectedCheckpointDigest,r.registryCount,r.registryHead,r.snapshotDigest,r.issuedAt,r.expiresAt,input.now,hex(proposal),hex(p.prepared.canonicalRecord),p.prepared.proposalDigest,r.candidateDigest].join('|'));
}
function prepare(path:string){
 const f=publicationFixture(),next=successorPublicationFixture(f);
 writeFileSync(path,JSON.stringify(f.input),{mode:0o600,flag:'wx'});
 writeFileSync(path+'.next',JSON.stringify(next),{mode:0o600,flag:'wx'});
 writeFileSync(path+'.witness',JSON.stringify(syntheticCheckpointWitness(f.input,next)),{mode:0o600,flag:'wx'});
 emit(f.input,firstAttemptId,1);
}
function readInput(path:string){return JSON.parse(readFileSync(path,'utf8')) as ReviewInput;}
function recover(path:string,proposalHex:string,recordHex:string,evidence:string,attemptId=firstAttemptId,snapshotGeneration=1,priorHex?:string){
 assert.ok(validAttempt(attemptId));
 const original=readInput(path);
 const expected=prepareJoinedCheckpointPublicationAttempt({review:original,attemptId,snapshotGeneration});
 const history=original.history.slice(0,-1);
 if(priorHex!==undefined){
  assert.match(priorHex,/^(?:[a-f0-9]{2})+$/);
  const [d,m,s]=JSON.parse(Buffer.from(priorHex,'hex').toString('utf8'));
  assert.equal(d,'checkpoint-record-v1');
  const [sd,b]=JSON.parse(m);assert.equal(sd,'checkpoint-signing-v1');assert.equal(m,checkpointSigningMessage(b));
  assert.equal(checkpointRecordDigest({body:b,signature:s}),original.trust.expectedCheckpointDigest);
  assert.equal(history.length,1);history[0]={body:b,signature:s};
 }else assert.equal(history.length,0);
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
 const p=prepareJoinedCheckpointPublicationAttempt({review:{...original,history:[...history,actual]},attemptId,snapshotGeneration});
 assert.equal(p.prepared.canonicalRecord,record);
 const proposalDigest=p.prepared.proposalDigest;
 assert.ok(evidence==='unknown'||/^[a-f0-9]{64}$/.test(evidence));
 const result=reviewCheckpointPublicationRecovery(p.envelope,[
  {kind:'submitted',proposalDigest,result:null},{kind:'response',proposalDigest,result:null},
  {kind:'reconciliation',proposalDigest,result:evidence==='unknown'?null:{attemptId,proposalDigest,kind:'committed',recordId:attemptId,evidenceDigest:evidence}}
 ]);
 assert.equal(result.status,evidence==='unknown'?'unknown':'committed-reference');assert.equal(result.execution,'disabled');
 // A coherently parsed but modified signature must fail the real verifier.
 const bad={body,signature:(signature[0]==='a'?'b':'a')+signature.slice(1)};
 assert.throws(()=>prepareJoinedCheckpointPublicationAttempt({review:{...original,history:[...history,bad]},attemptId,snapshotGeneration}));
 console.log(result.status);
}
// Trust is read from the independent fixture database by the runner, never
// from the candidate file or the publication database. All values synthetic.
function advancePin(path:string,proposalHex:string,recordHex:string,evidence:string,attemptId:string,generation:string,pinText:string){
 assert.ok(validAttempt(attemptId));
 assert.match(generation,/^[12]$/);
 assert.match(proposalHex,/^(?:[a-f0-9]{2})+$/);assert.match(recordHex,/^(?:[a-f0-9]{2})+$/);
 const [streamId,issuerId,publicKeySpkiHex,revision,expectedCheckpointDigest,...extra]=pinText.split('|');
 assert.equal(extra.length,0);assert.match(revision,/^(0|1|2)$/);
 const {trust:ignored,...candidate}=readInput(path);
 const p=reviewCheckpointTrustPinAdvance({streamId,issuerId,publicKeySpkiHex,expectedRevision:Number(revision),expectedCheckpointDigest},
  candidate,{attemptId,snapshotGeneration:Number(generation)},
  {proposal:Buffer.from(proposalHex,'hex').toString('utf8'),canonicalRecord:Buffer.from(recordHex,'hex').toString('utf8'),evidenceDigest:evidence});
 assert.equal(p.execution,'disabled');
 console.log([p.expectedPin.expectedRevision,p.expectedPin.expectedCheckpointDigest,p.nextPin.expectedRevision,p.nextPin.expectedCheckpointDigest,p.proposalDigest].join('|'));
}
// Materialization originates from the isolated test fixture at registration;
// recovery below reconstructs review inputs exclusively from persisted bytes.
function materialize(path:string){
 const i=readInput(path);
 console.log(hex(joinedPublicationSnapshotBytes(i.trust.streamId,i.registry,i.after)));
}
function decodeHex(value:string){
 assert.match(value,/^(?:[a-f0-9]{2})+$/);
 return Buffer.from(value,'hex').toString('utf8');
}
function recordFromHex(value:string){
 const raw=decodeHex(value),[domain,message,signature]=JSON.parse(raw);
 assert.equal(domain,'checkpoint-record-v1');
 assert.equal(raw,JSON.stringify([domain,message,signature]));
 const [signDomain,body]=JSON.parse(message);
 assert.equal(signDomain,'checkpoint-signing-v1');assert.equal(message,checkpointSigningMessage(body));
 const record={body,signature};
 assert.equal(checkpointRecordDigest(record),sha(raw));
 return record;
}
function advanceMaterializedPin(pinText:string,attemptId:string,generation:string,clock:string,proposalHex:string,recordHex:string,evidence:string,currentHex:string,currentDigest:string,priorHex:string,priorDigest:string,priorRecordHex:string,expectedPath?:string,inventoryPath?:string,authenticated=false){
 assert.ok(validAttempt(attemptId));assert.match(generation,/^[12]$/);assert.match(clock,/^[0-9]+$/);
 const [streamId,issuerId,publicKeySpkiHex,revision,expectedCheckpointDigest,...extra]=pinText.split('|');
 assert.equal(extra.length,authenticated?4:expectedPath?2:0);assert.match(revision,/^(0|1|2)$/);
 assert.equal(Number(generation),Number(revision)+1);
 const current={bytes:decodeHex(currentHex),digest:currentDigest},record=recordFromHex(recordHex);
 const hasPrior=generation==='2';
 if(!hasPrior)assert.deepEqual([priorHex,priorDigest,priorRecordHex],['-','-','-']);
 const prior=hasPrior?{bytes:decodeHex(priorHex),digest:priorDigest}:null;
 const history=hasPrior?[recordFromHex(priorRecordHex),record]:[record];
 const checkpoint={streamId,issuerId,publicKeySpkiHex,expectedRevision:Number(revision),expectedCheckpointDigest};
 const attempt={attemptId,snapshotGeneration:Number(generation)},receipt={proposal:decodeHex(proposalHex),canonicalRecord:decodeHex(recordHex),evidenceDigest:evidence};
 if(authenticated){
  assert.ok(expectedPath&&inventoryPath);assert.match(extra[0],/^[0-9]+$/);
  const witness=JSON.parse(readFileSync(expectedPath,'utf8'));
  const p=reviewAuthenticatedCheckpointTrustPinAdvance({witnessId:extra[2],publicKeySpkiHex:extra[3]},witness.attestations[Number(generation)-1],
   {checkpoint,inventory:{count:Number(extra[0]),headDigest:extra[1]}},JSON.parse(readFileSync(inventoryPath,'utf8')),history,Number(clock),attempt,current,prior,receipt);
  const a=p.expectedPin,b=p.nextPin;
  console.log([a.checkpoint.expectedRevision,a.checkpoint.expectedCheckpointDigest,b.checkpoint.expectedRevision,b.checkpoint.expectedCheckpointDigest,p.proposalDigest,a.inventory.count,a.inventory.headDigest,b.inventory.count,b.inventory.headDigest,p.witnessDigest].join('|'));
  return;
 }
 if(expectedPath&&inventoryPath){
  assert.match(extra[0],/^[0-9]+$/);
  const plan=JSON.parse(readFileSync(expectedPath,'utf8'));
  const expected=derivePublicationInventory(streamId,generation==='1'?plan.slice(0,2):plan);
  const p=reviewAnchoredCheckpointTrustPinAdvance({checkpoint,inventory:{count:Number(extra[0]),headDigest:extra[1]}},
   {count:expected.count,headDigest:expected.headDigest},JSON.parse(readFileSync(inventoryPath,'utf8')),
   history,Number(clock),attempt,current,prior,receipt);
  const a=p.expectedPin,b=p.nextPin;
  console.log([a.checkpoint.expectedRevision,a.checkpoint.expectedCheckpointDigest,b.checkpoint.expectedRevision,b.checkpoint.expectedCheckpointDigest,p.proposalDigest,a.inventory.count,a.inventory.headDigest,b.inventory.count,b.inventory.headDigest].join('|'));
  return;
 }
 const p=reviewMaterializedCheckpointTrustPinAdvance(checkpoint,history,Number(clock),attempt,current,prior,receipt);
 assert.equal(p.execution,'disabled');
 console.log([p.expectedPin.expectedRevision,p.expectedPin.expectedCheckpointDigest,p.nextPin.expectedRevision,p.nextPin.expectedCheckpointDigest,p.proposalDigest].join('|'));
}
function main(args:readonly string[]){
 if(args[0]==='prepare'&&args.length===2)prepare(args[1]);
 else if(args[0]==='recover'&&args.length===5)recover(args[1],args[2],args[3],args[4]);
 else if(args[0]==='next'&&args.length===4&&args[3]==='2')emit(readInput(args[1]),args[2],2);
 else if(args[0]==='recover-next'&&args.length===7)recover(args[1],args[2],args[3],args[4],args[5],2,args[6]);
 else if(args[0]==='advance-pin'&&args.length===8)advancePin(args[1],args[2],args[3],args[4],args[5],args[6],args[7]);
 else if(args[0]==='materialize'&&args.length===2)materialize(args[1]);
 else if(args[0]==='advance-materialized-pin'&&args.length===13)advanceMaterializedPin(args[1],args[2],args[3],args[4],args[5],args[6],args[7],args[8],args[9],args[10],args[11],args[12]);
 else if(args[0]==='advance-anchored-pin'&&args.length===15)advanceMaterializedPin(args[1],args[2],args[3],args[4],args[5],args[6],args[7],args[8],args[9],args[10],args[11],args[12],args[13],args[14]);
 else if(args[0]==='advance-authenticated-pin'&&args.length===15)advanceMaterializedPin(args[1],args[2],args[3],args[4],args[5],args[6],args[7],args[8],args[9],args[10],args[11],args[12],args[13],args[14],true);
 else if(args[0]==='witness-pin'&&args.length===2){const p=JSON.parse(readFileSync(args[1],'utf8')).witnessPin;console.log([p.witnessId,p.publicKeySpkiHex].join('|'));}
 else if(args[0]==='inventory-genesis'&&args.length===2)console.log(derivePublicationInventory(args[1],[]).headDigest);
 else throw Error('INVALID_SIGNED_FIXTURE_ARGUMENTS');
}
main(process.argv.slice(2));
