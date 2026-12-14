// Inactive composition. No signing, allocation, persistence or authority.
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewUnifiedTransactionInventory} from './workflow-unified-transaction-inventory-review.ts';
import {fencingReviewHead} from './workflow-writer-fencing-transaction.ts';
import {reviewRegistryCoverage} from './workflow-registry-coverage-review.ts';
import {reviewCheckpointLifecycle} from './workflow-checkpoint-lifecycle-review.ts';
type Snapshot=Readonly<{namespaceId:string;inventory:Parameters<typeof reviewUnifiedTransactionInventory>[0]}>;
const fail=():never=>{throw Error('CHECKPOINT_COVERAGE_COMPOSITION_INVALID');};
export function reviewCheckpointCoverage(streamId:unknown,trust:unknown,registry:unknown,history:unknown,snapshots:readonly Snapshot[],now:unknown){
 const d=snapshotChronologyData({streamId,trust,registry,history,snapshots,now});
 if(!Array.isArray(d.snapshots)||d.snapshots.length>128)return fail();
 const joined=new Map<string,string>();
 const projections=d.snapshots.map(s=>{
  if(!s||typeof s!=='object'||Object.keys(s).length!==2||!Object.hasOwn(s,'namespaceId')||!Object.hasOwn(s,'inventory'))return fail();
  const i=s.inventory,r=reviewUnifiedTransactionInventory(i),j=i.joined;
  if(joined.has(j.namespaceDigest)||r.chronologyHead!==i.checkpoint.headDigest)return fail();
  joined.set(j.namespaceDigest,r.joinedDigest);
  return {namespaceId:s.namespaceId,chronology:{namespaceDigest:j.namespaceDigest,membershipRevision:i.membershipRevision,members:j.members,namespaceEvents:j.namespaceEvents,
   objects:j.objects.map(o=>({objectId:o.identity.scope.objectId,identityDigest:fencingReviewHead(o.identity,[]).journalDigest,events:o.events})),commits:i.commits,checkpoint:i.checkpoint},
   physicalObjects:j.objects.map(o=>({objectId:o.identity.scope.objectId,physicalDigest:o.identity.physicalKeyDigest})),
   pairedAttempts:i.pairedAttempts,namespaceAttempts:i.namespaceAttempts,inventoryCheckpoint:i.inventoryCheckpoint};
 });
 const coverage=reviewRegistryCoverage(d.streamId,d.registry,projections);
 const manifests=coverage.manifests.map(m=>{const joinedDigest=joined.get(m.namespaceDigest);if(joinedDigest===undefined)return fail();return Object.freeze({...m,joinedDigest});});
 const checkpoint=reviewCheckpointLifecycle(d.trust,d.registry,d.history,manifests,d.now);
 if(checkpoint.registryHead!==coverage.registryHead||checkpoint.registryCount!==coverage.registryCount)return fail();
 return Object.freeze({status:'checkpoint-coverage-references-only' as const,execution:'disabled' as const,coverage,checkpoint});
}
