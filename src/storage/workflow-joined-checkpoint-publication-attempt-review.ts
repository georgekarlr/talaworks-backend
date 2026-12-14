// Prepared composition; no database, signature issuer or publication API.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewJoinedHistoricalCheckpointPublication} from './workflow-checkpoint-coverage-review.ts';
import {prepareCheckpointPublicationAttempt} from './workflow-checkpoint-publication-attempt-review.ts';
type ReviewInput=Parameters<typeof reviewJoinedHistoricalCheckpointPublication>[0];
const fail=():never=>{throw Error('JOINED_CHECKPOINT_PUBLICATION_ATTEMPT_INVALID');};
// Digest of the complete decoded candidate registry and joined snapshots.
// Order is intentionally significant. Not the Phase 24 synthetic SQL digest.
export function joinedPublicationSnapshotBytes(streamId:unknown,registry:unknown,after:unknown){
 return JSON.stringify(['joined-publication-snapshot-v1',snapshotChronologyData({streamId,registry,after})]);
}
export function joinedPublicationSnapshotDigest(streamId:unknown,registry:unknown,after:unknown){
 return createHash('sha256').update(joinedPublicationSnapshotBytes(streamId,registry,after)).digest('hex');
}
export function prepareJoinedCheckpointPublicationAttempt(raw:Readonly<{review:ReviewInput;attemptId:string;snapshotGeneration:number}>){
 const d=snapshotChronologyData(raw);
 if(!d||typeof d!=='object'||Object.keys(d).length!==3||!['review','attemptId','snapshotGeneration'].every(k=>Object.hasOwn(d,k)))return fail();
 const candidate=reviewJoinedHistoricalCheckpointPublication(d.review);
 const history=d.review.history;
 if(!Array.isArray(history)||history.length!==candidate.candidateRevision)return fail();
 const signature=history[history.length-1].signature;
 const snapshotDigest=joinedPublicationSnapshotDigest(candidate.streamId,d.review.registry,d.review.after);
 const envelope=Object.freeze({attemptId:d.attemptId,candidate,signature,snapshotGeneration:d.snapshotGeneration,snapshotDigest});
 return Object.freeze({envelope,prepared:prepareCheckpointPublicationAttempt(envelope)});
}
