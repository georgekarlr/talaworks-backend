// Synthetic witness fixture: distinct ephemeral key, signed plan created
// before any DB readback. No private key serialized or operational signer.
import {generateKeyPairSync,sign} from 'node:crypto';
import {checkpointWitnessSigningMessage} from '../../src/storage/workflow-checkpoint-witness-review.ts';
import {prepareJoinedCheckpointPublicationAttempt} from '../../src/storage/workflow-joined-checkpoint-publication-attempt-review.ts';
import {derivePublicationInventory} from '../../src/storage/workflow-publication-inventory-review.ts';
import type {publicationFixture,successorPublicationFixture} from './joined-checkpoint-publication-fixture.ts';
type Input=ReturnType<typeof publicationFixture>['input']|ReturnType<typeof successorPublicationFixture>;
export function syntheticCheckpointWitness(first:Input,next:Input){
 const {privateKey,publicKey}=generateKeyPairSync('ed25519');
 const witnessPin={witnessId:'10000000-0000-4000-8000-000000000903',publicKeySpkiHex:publicKey.export({format:'der',type:'spki'}).toString('hex')};
 function proposal(input:Input,revision:number,id:number){
  const p=prepareJoinedCheckpointPublicationAttempt({review:input,snapshotGeneration:revision,attemptId:'10000000-0000-4000-8000-'+String(id).padStart(12,'0')}).prepared;
  return {p,row:{attemptId:p.request.attemptId,proposalDigest:p.proposalDigest,recordDigest:p.request.candidateDigest,revision}};
 }
 const a=proposal(first,1,950),b=proposal(next,2,951),c=proposal(next,2,952),stream=first.trust.streamId;
 const events=[{kind:'submitted',...a.row},{kind:'committed',...a.row},{kind:'submitted',...b.row},{kind:'submitted',...c.row},{kind:'committed',...b.row}];
 const gen=derivePublicationInventory(stream,[]),one=derivePublicationInventory(stream,events.slice(0,2)),two=derivePublicationInventory(stream,events);
 function signed(input:Input,v:typeof a,old:typeof gen,result:typeof gen,previousSnapshotDigest:string|null){
  const r=v.p.request;
  const body={witnessId:witnessPin.witnessId,streamId:r.streamId,issuerId:r.issuerId,expectedRevision:r.expectedRevision,expectedCheckpointDigest:r.expectedCheckpointDigest,
   expectedInventoryCount:old.count,expectedInventoryHead:old.headDigest,nextRevision:r.candidateRevision,nextCheckpointDigest:r.candidateDigest,
   nextInventoryCount:result.count,nextInventoryHead:result.headDigest,proposalDigest:v.p.proposalDigest,snapshotDigest:r.snapshotDigest,previousSnapshotDigest,
   issuedAt:input.now-100,expiresAt:input.now+1000};
  return {body,signature:sign(null,Buffer.from(checkpointWitnessSigningMessage(body),'utf8'),privateKey).toString('hex')};
 }
 return {witnessPin,attestations:[signed(first,a,gen,one,null),signed(next,b,one,two,a.p.request.snapshotDigest)]};
}
