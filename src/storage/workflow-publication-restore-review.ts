// Offline restore reference only. A separately retained expected seal is
// necessary; accepting a seal supplied by the restored database is unsafe.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewFullPublicationArchive} from './workflow-full-publication-archive-review.ts';
const fail=():never=>{throw Error('PUBLICATION_RESTORE_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const keys=fields.split(','),proto=Object.getPrototypeOf(raw);
 if((proto!==null&&proto!==Object.prototype)||Reflect.ownKeys(raw).length!==keys.length)return fail();
 const out:Record<string,unknown>=Object.create(null);
 for(const k of keys){const d=Object.getOwnPropertyDescriptor(raw,k);if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();out[k]=d.value;}
 return out;
}
// Compute from fully verified public evidence. The seal is a commitment,
// not a signature or proof of external custody or time.
export function derivePublicationRestoreSeal(rawWitness:unknown,rawPin:unknown,rawRows:unknown,rawEvidence:unknown){
 const witness=snapshotChronologyData(rawWitness),pin=snapshotChronologyData(rawPin),rows=snapshotChronologyData(rawRows);
 const result=reviewFullPublicationArchive(witness,pin,rows,rawEvidence);
 if(!Array.isArray(rawEvidence)||rawEvidence.length!==result.revision)return fail();
 const archives=rawEvidence.map((raw,i)=>{
  const r=exact(raw,'revision,digest,bytes');
  if(r.revision!==i+1||!hash(r.digest))return fail();
  return Object.freeze({revision:r.revision,digest:r.digest});
 });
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
