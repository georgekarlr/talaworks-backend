// Inactive trust-pin advancement review. No durable store, issuer, I/O or authority.
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {prepareJoinedCheckpointPublicationAttempt} from './workflow-joined-checkpoint-publication-attempt-review.ts';
import {reviewCheckpointPublicationRecovery} from './workflow-checkpoint-publication-attempt-review.ts';
import type {reviewJoinedHistoricalCheckpointPublication} from './workflow-checkpoint-coverage-review.ts';

type Candidate = Omit<Parameters<typeof reviewJoinedHistoricalCheckpointPublication>[0], 'trust'>;
const fail=():never=>{throw Error('CHECKPOINT_TRUST_PIN_ADVANCE_INVALID');};
// Read exact own data properties without invoking getters. Canonical publication
// strings may exceed the ordinary chronology snapshot's per-string limit.
function exact(raw:unknown,fields:readonly string[]){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const proto=Object.getPrototypeOf(raw),keys=Reflect.ownKeys(raw);
 if((proto!==null&&proto!==Object.prototype)||keys.length!==fields.length)return fail();
 const result:Record<string,unknown>=Object.create(null);
 for(const k of fields){
  const d=Object.getOwnPropertyDescriptor(raw,k);
  if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();
  result[k]=d.value;
 }
 return result;
}

// The expected pin must come from an independent trusted store, not the
// publication readback. This function only proposes a single CAS transition.
// Even matching evidence is a supplied reference, not proof of persistence.
export function reviewCheckpointTrustPinAdvance(rawPin:unknown,rawCandidate:Candidate,rawAttempt:unknown,rawReadback:unknown){
 const pin=exact(snapshotChronologyData(rawPin),['streamId','issuerId','publicKeySpkiHex','expectedRevision','expectedCheckpointDigest']);
 const candidate=snapshotChronologyData(rawCandidate);
 exact(candidate,['registry','history','before','after','now']);
 const attempt=exact(snapshotChronologyData(rawAttempt),['attemptId','snapshotGeneration']);
 if(typeof attempt.attemptId!=='string'||typeof attempt.snapshotGeneration!=='number'||!Number.isSafeInteger(attempt.snapshotGeneration)||attempt.snapshotGeneration<1)return fail();
 const read=exact(rawReadback,['proposal','canonicalRecord','evidenceDigest']);
 const p=prepareJoinedCheckpointPublicationAttempt({review:{...candidate,trust:pin},attemptId:attempt.attemptId,snapshotGeneration:attempt.snapshotGeneration});
 const r=p.prepared.request,proposalDigest=p.prepared.proposalDigest;
 if(read.proposal!==JSON.stringify(['checkpoint-publication-attempt-v1',r])||
  read.canonicalRecord!==p.prepared.canonicalRecord||read.evidenceDigest!==p.prepared.committedEvidenceDigest)return fail();
 const recovered=reviewCheckpointPublicationRecovery(p.envelope,[
  {kind:'submitted',proposalDigest,result:null},
  {kind:'reconciliation',proposalDigest,result:{attemptId:r.attemptId,proposalDigest,kind:'committed',recordId:r.attemptId,evidenceDigest:read.evidenceDigest}}
 ]);
 if(recovered.status!=='committed-reference'||recovered.conflict||typeof pin.publicKeySpkiHex!=='string')return fail();
 const expectedPin=Object.freeze({streamId:r.streamId,issuerId:r.issuerId,publicKeySpkiHex:pin.publicKeySpkiHex,
  expectedRevision:r.expectedRevision,expectedCheckpointDigest:r.expectedCheckpointDigest});
 const nextPin=Object.freeze({...expectedPin,expectedRevision:r.candidateRevision,expectedCheckpointDigest:r.candidateDigest});
 return Object.freeze({status:'pin-advance-reference-only' as const,execution:'disabled' as const,expectedPin,nextPin,proposalDigest});
}
