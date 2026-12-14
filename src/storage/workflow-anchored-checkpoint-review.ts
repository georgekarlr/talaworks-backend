// Inactive composition. The next inventory commitment MUST be independently
// acquired; the publication database cannot authenticate its own completeness.
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {derivePublicationInventory,reviewPublicationInventory} from './workflow-publication-inventory-review.ts';
import {reviewMaterializedCheckpointTrustPinAdvance} from './workflow-materialized-checkpoint-review.ts';
const fail=():never=>{throw Error('ANCHORED_PUBLICATION_INVENTORY_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
function exact(v:unknown,keys:string[]){
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).length!==keys.length||keys.some(k=>!Object.hasOwn(v,k)))return fail();
 return v as Record<string,unknown>;
}
function commitment(raw:unknown){
 const p=exact(snapshotChronologyData(raw),['count','headDigest']);
 if(typeof p.count!=='number'||!Number.isSafeInteger(p.count)||p.count<0||p.count>512||!hash(p.headDigest))return fail();
 return Object.freeze({count:p.count,headDigest:p.headDigest});
}
type MaterializedArgs=Parameters<typeof reviewMaterializedCheckpointTrustPinAdvance>;
// Accept only independently sourced expected-next commitment, not a digest
// derived from the database response. The history is a bounded fixture model.
export function reviewAnchoredCheckpointTrustPinAdvance(rawPin:unknown,rawNextInventory:unknown,rawReadback:unknown,
 history:MaterializedArgs[1],now:MaterializedArgs[2],attempt:MaterializedArgs[3],
 current:MaterializedArgs[4],previous:MaterializedArgs[5],receipt:MaterializedArgs[6]){
 const pin=exact(snapshotChronologyData(rawPin),['checkpoint','inventory']);
 const prior=commitment(pin.inventory),next=commitment(rawNextInventory);
 const read=exact(snapshotChronologyData(rawReadback),['events','attempts','records']);
 const p=reviewMaterializedCheckpointTrustPinAdvance(pin.checkpoint,history,now,attempt,current,previous,receipt);
 const reviewed=reviewPublicationInventory(p.expectedPin.streamId,next,read.events,read.attempts,read.records);
 if(next.count<=prior.count||reviewed.committedRevision!==p.nextPin.expectedRevision)return fail();
 const prefix=derivePublicationInventory(p.expectedPin.streamId,reviewed.events.slice(0,prior.count).map(e=>({
  kind:e.kind,attemptId:e.attemptId,proposalDigest:e.proposalDigest,recordDigest:e.recordDigest,revision:e.revision
 })));
 if(prefix.headDigest!==prior.headDigest||prefix.committedRevision!==p.expectedPin.expectedRevision)return fail();
 const lastPrior=prefix.events.at(-1),last=reviewed.events.at(-1);
 if(p.expectedPin.expectedRevision===0?prior.count!==0:(!lastPrior||lastPrior.kind!=='committed'||lastPrior.recordDigest!==p.expectedPin.expectedCheckpointDigest))return fail();
 if(!last||last.kind!=='committed'||last.proposalDigest!==p.proposalDigest||last.recordDigest!==p.nextPin.expectedCheckpointDigest)return fail();
 return Object.freeze({status:'anchored-pin-advance-reference-only' as const,execution:'disabled' as const,
  expectedPin:Object.freeze({checkpoint:p.expectedPin,inventory:prior}),nextPin:Object.freeze({checkpoint:p.nextPin,inventory:next}),proposalDigest:p.proposalDigest});
}
