// Offline restore reference only. A separately retained expected seal is
// necessary; accepting a seal supplied by the restored database is unsafe.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewFullPublicationArchive,snapshotPublicationArchiveEvidence} from './workflow-full-publication-archive-review.ts';
const fail=():never=>{throw Error('PUBLICATION_RESTORE_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
// Compute from fully verified public evidence. The seal is a commitment,
// not a signature or proof of external custody or time.
export function derivePublicationRestoreSeal(rawWitness:unknown,rawPin:unknown,rawRows:unknown,rawEvidence:unknown){
 const witness=snapshotChronologyData(rawWitness),pin=snapshotChronologyData(rawPin),rows=snapshotChronologyData(rawRows);
 // Capture once, then use the same immutable evidence for replay and sealing.
 const evidence=snapshotPublicationArchiveEvidence(rawEvidence);
 const result=reviewFullPublicationArchive(witness,pin,rows,evidence);
 const archives=evidence.map(r=>Object.freeze({revision:r.revision,digest:r.digest}));
 const commitment=JSON.stringify(['checkpoint-publication-restore-seal-v1',witness,pin,result.witnessDigests,archives]);
 const seal=createHash('sha256').update(commitment,'utf8').digest('hex');
 return Object.freeze({seal,revision:result.revision,inventoryCount:result.inventoryCount,unresolved:result.unresolved,execution:'disabled' as const,freshness:'not-established' as const});
}
export function reviewPublicationRestore(rawExpectedSeal:unknown,witness:unknown,pin:unknown,rows:unknown,evidence:unknown){
 if(!hash(rawExpectedSeal))return fail();
 const r=derivePublicationRestoreSeal(witness,pin,rows,evidence);
 if(r.seal!==rawExpectedSeal)return fail();
 return Object.freeze({...r,status:'historical-restore-reference-only' as const});
}
