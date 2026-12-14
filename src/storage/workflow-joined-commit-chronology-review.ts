// Inactive composition only. Both projections and the checkpoint are supplied
// references, never proof of durable atomicity or authenticated provenance.
import {reviewCommitChronology,snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewJoinedFencing} from './workflow-joined-fencing-review.ts';
import {fencingReviewHead} from './workflow-writer-fencing-transaction.ts';
type JoinedInput=Parameters<typeof reviewJoinedFencing>[0];
export function reviewJoinedCommitChronology(input:JoinedInput,membershipRevision:unknown,commits:unknown,checkpoint:unknown){
 const j=snapshotChronologyData(input);
 const joined=reviewJoinedFencing(j);
 const chronology=reviewCommitChronology({namespaceDigest:j.namespaceDigest,membershipRevision,members:j.members,
  namespaceEvents:j.namespaceEvents,objects:j.objects.map(o=>({objectId:o.identity.scope.objectId,
   identityDigest:fencingReviewHead(o.identity,[]).journalDigest,events:o.events})),commits,checkpoint});
 return Object.freeze({status:'references-consistent-only' as const,execution:'disabled' as const,
  joinedDigest:joined.joinedDigest,chronology});
}
