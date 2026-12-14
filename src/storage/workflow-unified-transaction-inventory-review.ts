// Inactive composition: one supplied snapshot, two lanes, one inventory.
// This is not a database transaction or authenticated completeness proof.
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewCrossLaneInventory} from './workflow-cross-lane-inventory-review.ts';
import {reviewJoinedTransactionBindings,transactionBindingCheckpoint} from './workflow-joined-transaction-binding-review.ts';
import {reviewNamespaceIssuanceBindings,namespaceIssuanceCheckpoint} from './workflow-namespace-issuance-review.ts';
import {fencingReviewHead} from './workflow-writer-fencing-transaction.ts';
type JoinedInput=Parameters<typeof reviewJoinedTransactionBindings>[0]['joined'];
const fail=():never=>{throw Error('UNIFIED_TRANSACTION_INVENTORY_INVALID');};
type Input=Readonly<{joined:JoinedInput;membershipRevision:number;commits:unknown;checkpoint:Readonly<{commitCount:number;headDigest:string}>;pairedAttempts:unknown;namespaceAttempts:unknown;inventoryCheckpoint:unknown}>;
function exact(v:unknown,fields:string){
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 const keys=fields.split(',');if(Object.keys(v).length!==keys.length||keys.some(k=>!Object.hasOwn(v,k)))return fail();
}
export function reviewUnifiedTransactionInventory(raw:Input){
 const d=snapshotChronologyData(raw);
 exact(d,'joined,membershipRevision,commits,checkpoint,pairedAttempts,namespaceAttempts,inventoryCheckpoint');
 exact(d.checkpoint,'commitCount,headDigest');
 const head=d.checkpoint.headDigest;
 const inventory=reviewCrossLaneInventory({namespaceDigest:d.joined.namespaceDigest,membershipRevision:d.membershipRevision,
  chronologyHead:head,commits:d.commits,pairedAttempts:d.pairedAttempts,namespaceAttempts:d.namespaceAttempts,checkpoint:d.inventoryCheckpoint});
 // Derive subordinate checkpoints from the same immutable inventory only
 // after checking the supplied combined checkpoint. Never mix snapshots.
 const paired=reviewJoinedTransactionBindings({joined:d.joined,membershipRevision:d.membershipRevision,commits:d.commits,
  checkpoint:d.checkpoint,attempts:d.pairedAttempts,bindingCheckpoint:transactionBindingCheckpoint(head,d.pairedAttempts)});
 const namespace=reviewNamespaceIssuanceBindings({chronology:{namespaceDigest:d.joined.namespaceDigest,membershipRevision:d.membershipRevision,
  members:d.joined.members,namespaceEvents:d.joined.namespaceEvents,objects:d.joined.objects.map(o=>({objectId:o.identity.scope.objectId,
   identityDigest:fencingReviewHead(o.identity,[]).journalDigest,events:o.events})),commits:d.commits,checkpoint:d.checkpoint},
  attempts:d.namespaceAttempts,checkpoint:namespaceIssuanceCheckpoint(head,d.namespaceAttempts)});
 if(paired.chronologyHead!==head||namespace.chronologyHead!==head||paired.binding.namespaceDispatches!==namespace.dispatchCount||
  paired.binding.committed+namespace.committed!==inventory.committed||paired.binding.rejected+namespace.rejected!==inventory.rejected||
  paired.binding.unknown+namespace.unknown!==inventory.unknown||paired.binding.conflicted+namespace.conflicted!==inventory.conflicted)return fail();
 return Object.freeze({status:'inventory-references-consistent-only' as const,execution:'disabled' as const,chronologyHead:head,
  joinedDigest:paired.joinedDigest,inventory,paired:paired.binding,namespace});
}
