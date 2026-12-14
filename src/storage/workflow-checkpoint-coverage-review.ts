// Inactive composition. No signing, allocation, persistence or authority.
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewUnifiedTransactionInventory} from './workflow-unified-transaction-inventory-review.ts';
import {fencingReviewHead} from './workflow-writer-fencing-transaction.ts';
import {reviewRegistryCoverage} from './workflow-registry-coverage-review.ts';
import {reviewCheckpointLifecycle} from './workflow-checkpoint-lifecycle-review.ts';
import {reviewHistoricalCheckpointPublication} from './workflow-historical-checkpoint-publication-review.ts';
type Snapshot=Readonly<{namespaceId:string;inventory:Parameters<typeof reviewUnifiedTransactionInventory>[0]}>;
const fail=():never=>{throw Error('CHECKPOINT_COVERAGE_COMPOSITION_INVALID');};
// Both current and historical checkpoint reviews derive the same projection
// and joined digest from full lane replay, never a caller-supplied joined digest.
export function deriveJoinedCheckpointSnapshot(raw:Snapshot){
 const s=snapshotChronologyData(raw);
 if(!s||typeof s!=='object'||Object.keys(s).length!==2||!Object.hasOwn(s,'namespaceId')||!Object.hasOwn(s,'inventory'))return fail();
 const i=s.inventory,r=reviewUnifiedTransactionInventory(i),j=i.joined;
 if(r.chronologyHead!==i.checkpoint.headDigest)return fail();
 return Object.freeze({joinedDigest:r.joinedDigest,projection:Object.freeze({namespaceId:s.namespaceId,chronology:{namespaceDigest:j.namespaceDigest,membershipRevision:i.membershipRevision,members:j.members,namespaceEvents:j.namespaceEvents,
   objects:j.objects.map(o=>({objectId:o.identity.scope.objectId,identityDigest:fencingReviewHead(o.identity,[]).journalDigest,events:o.events})),commits:i.commits,checkpoint:i.checkpoint},
   physicalObjects:j.objects.map(o=>({objectId:o.identity.scope.objectId,physicalDigest:o.identity.physicalKeyDigest})),
   pairedAttempts:i.pairedAttempts,namespaceAttempts:i.namespaceAttempts,inventoryCheckpoint:i.inventoryCheckpoint})});
}
export function reviewCheckpointCoverage(streamId:unknown,trust:unknown,registry:unknown,history:unknown,snapshots:readonly Snapshot[],now:unknown){
 const d=snapshotChronologyData({streamId,trust,registry,history,snapshots,now});
 if(!Array.isArray(d.snapshots)||d.snapshots.length>128)return fail();
 const derived=d.snapshots.map(deriveJoinedCheckpointSnapshot);
 const joined=new Map(derived.map(s=>[s.projection.chronology.namespaceDigest,s.joinedDigest]));
 const coverage=reviewRegistryCoverage(d.streamId,d.registry,derived.map(s=>s.projection));
 const manifests=coverage.manifests.map(m=>{const joinedDigest=joined.get(m.namespaceDigest);if(joinedDigest===undefined)return fail();return Object.freeze({...m,joinedDigest});});
 const checkpoint=reviewCheckpointLifecycle(d.trust,d.registry,d.history,manifests,d.now);
 if(checkpoint.registryHead!==coverage.registryHead||checkpoint.registryCount!==coverage.registryCount)return fail();
 return Object.freeze({status:'checkpoint-coverage-references-only' as const,execution:'disabled' as const,coverage,checkpoint});
}
export function reviewJoinedHistoricalCheckpointPublication(raw:Readonly<{trust:unknown;registry:unknown;history:unknown;before:readonly Snapshot[];after:readonly Snapshot[];now:unknown}>){
 const d=snapshotChronologyData(raw);
 const fields=['trust','registry','history','before','after','now'];
 if(!d||typeof d!=='object'||Object.keys(d).length!==fields.length||fields.some(k=>!Object.hasOwn(d,k))||
  !Array.isArray(d.before)||d.before.length>128||!Array.isArray(d.after)||d.after.length>128)return fail();
 return reviewHistoricalCheckpointPublication({...d,before:d.before.map(deriveJoinedCheckpointSnapshot),after:d.after.map(deriveJoinedCheckpointSnapshot)});
}
