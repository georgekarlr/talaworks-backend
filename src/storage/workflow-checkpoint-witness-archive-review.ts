// Inactive historical witness archive verification. No live freshness,
// publication replay, authority, clock or storage access.
import {authenticateCheckpointWitness} from './workflow-checkpoint-witness-review.ts';
import {checkpointGenesis} from './workflow-checkpoint-lifecycle-review.ts';
import {derivePublicationInventory} from './workflow-publication-inventory-review.ts';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
const fail=():never=>{throw Error('CHECKPOINT_WITNESS_ARCHIVE_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
function exact(v:unknown,fields:string){
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 const keys=fields.split(',');
 if(Object.keys(v).length!==keys.length||keys.some(k=>!Object.hasOwn(v,k)))return fail();
 return v as Record<string,unknown>;
}
// Archive bytes are small ASCII canonical JSON. Strict byte equality rejects
// noncanonical JSON, duplicate fields, trailing data and alternate encoding.
export function readArchivedCheckpointWitness(rawWitnessPin:unknown,bytes:unknown,expectedDigest:unknown){
 if(typeof bytes!=='string'||bytes.length===0||bytes.length>8192||Buffer.byteLength(bytes,'utf8')>8192||!hash(expectedDigest))return fail();
 let envelope:unknown,message:unknown;
 try{
  envelope=JSON.parse(bytes);
  if(!Array.isArray(envelope)||envelope.length!==3||envelope[0]!=='checkpoint-inventory-witness-record-v1'||typeof envelope[1]!=='string')return fail();
  message=JSON.parse(envelope[1]);
 }catch{return fail();}
 if(!Array.isArray(message)||message.length!==2||message[0]!=='checkpoint-inventory-witness-v1')return fail();
 const a=authenticateCheckpointWitness(rawWitnessPin,{body:message[1],signature:envelope[2]});
 if(a.witnessBytes!==bytes||a.witnessDigest!==expectedDigest)return fail();
 return a;
}
// The expected final checkpoint/inventory pin must be independently trusted.
// A source that supplies both history and the expected head can hide rollback.
export function reviewCheckpointWitnessArchive(rawWitnessPin:unknown,rawFinalPin:unknown,rawRows:unknown){
 const w=exact(snapshotChronologyData(rawWitnessPin),'witnessId,publicKeySpkiHex');
 const pin=exact(snapshotChronologyData(rawFinalPin),'checkpoint,inventory');
 const cp=exact(pin.checkpoint,'streamId,issuerId,publicKeySpkiHex,expectedRevision,expectedCheckpointDigest');
 const ip=exact(pin.inventory,'count,headDigest');
 if(w.witnessId===cp.issuerId||w.publicKeySpkiHex===cp.publicKeySpkiHex||typeof cp.expectedRevision!=='number'||!Number.isSafeInteger(cp.expectedRevision)||cp.expectedRevision<1||cp.expectedRevision>128)return fail();
 const rows=snapshotChronologyData(rawRows);
 if(!Array.isArray(rows)||rows.length!==cp.expectedRevision)return fail();
 let priorDigest=checkpointGenesis(cp.streamId,cp.issuerId,cp.publicKeySpkiHex),priorCount:unknown=0,priorHead:unknown=derivePublicationInventory(cp.streamId,[]).headDigest,priorSnapshot:unknown=null;
 let priorIssued=0;
 const digests:string[]=[];
 for(let i=0;i<rows.length;i++){
  const r=exact(rows[i],'revision,digest,previousDigest,proposalDigest,inventoryCount,inventoryHead,witnessDigest,witnessBytes');
  const a=readArchivedCheckpointWitness(w,r.witnessBytes,r.witnessDigest),b=a.body;
  if(r.revision!==i+1||b.expectedRevision!==i||b.nextRevision!==r.revision||
   b.streamId!==cp.streamId||b.issuerId!==cp.issuerId||
   b.expectedCheckpointDigest!==priorDigest||r.previousDigest!==priorDigest||b.nextCheckpointDigest!==r.digest||!hash(r.digest)||
   b.expectedInventoryCount!==priorCount||b.expectedInventoryHead!==priorHead||b.nextInventoryCount!==r.inventoryCount||b.nextInventoryHead!==r.inventoryHead||
   b.proposalDigest!==r.proposalDigest||b.previousSnapshotDigest!==priorSnapshot||typeof b.issuedAt!=='number'||b.issuedAt<priorIssued)return fail();
  priorDigest=r.digest;priorCount=r.inventoryCount;priorHead=r.inventoryHead;priorSnapshot=b.snapshotDigest;priorIssued=b.issuedAt;digests.push(a.witnessDigest);
 }
 if(priorDigest!==cp.expectedCheckpointDigest||priorCount!==ip.count||priorHead!==ip.headDigest)return fail();
 return Object.freeze({status:'historical-witness-archive-reference-only' as const,execution:'disabled' as const,freshness:'not-established' as const,revision:cp.expectedRevision,checkpointDigest:priorDigest,inventoryCount:priorCount,inventoryHead:priorHead,witnessDigests:Object.freeze(digests)});
}
