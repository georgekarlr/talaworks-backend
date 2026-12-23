// Inactive recovery custody contract: signatures authenticate a retained
// seal chain, but only an independently retained latest head detects rollback.
import {createHash,createPublicKey,verify} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewPublicationRestore} from './workflow-publication-restore-review.ts';
const fail=():never=>{throw Error('RECOVERY_CUSTODY_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const key=(v:unknown):v is string=>typeof v==='string'&&/^302a300506032b6570032100[a-f0-9]{64}$/.test(v);
const revision=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=1&&v<=128;
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v),'utf8').digest('hex');
function exact(v:unknown,fields:string){
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 const keys=fields.split(',');
 if(Object.keys(v).length!==keys.length||keys.some(k=>!Object.hasOwn(v,k)))return fail();
 return v as Record<string,unknown>;
}
export function recoveryCustodyGenesis(custodianId:unknown,streamId:unknown,publicKeySpkiHex:unknown){
 if(!id(custodianId)||!id(streamId)||!key(publicKeySpkiHex))return fail();
 return sha(['publication-recovery-custody-genesis-v1',custodianId,streamId,publicKeySpkiHex]);
}
function body(raw:unknown){
 const b=exact(snapshotChronologyData(raw),'custodianId,streamId,revision,seal,previousDigest');
 if(!id(b.custodianId)||!id(b.streamId)||!revision(b.revision)||!hash(b.seal)||!hash(b.previousDigest))return fail();
 return Object.freeze({custodianId:b.custodianId,streamId:b.streamId,revision:b.revision,seal:b.seal,previousDigest:b.previousDigest});
}
export function recoveryCustodySigningMessage(raw:unknown){
 return JSON.stringify(['publication-recovery-custody-signing-v1',body(raw)]);
}
export function recoveryCustodyRecordDigest(raw:unknown){
 const r=exact(snapshotChronologyData(raw),'body,signature');
 if(typeof r.signature!=='string'||!/^[a-f0-9]{128}$/.test(r.signature))return fail();
 return sha(['publication-recovery-custody-record-v1',recoveryCustodySigningMessage(r.body),r.signature]);
}
export function reviewRecoveryCustody(rawPin:unknown,rawRecords:unknown){
 const p=exact(snapshotChronologyData(rawPin),'custodianId,streamId,publicKeySpkiHex,expectedRevision,expectedDigest');
 if(!id(p.custodianId)||!id(p.streamId)||!key(p.publicKeySpkiHex)||!revision(p.expectedRevision)||!hash(p.expectedDigest))return fail();
 const records=snapshotChronologyData(rawRecords);
 if(!Array.isArray(records)||records.length!==p.expectedRevision)return fail();
 let pub:ReturnType<typeof createPublicKey>;
 try{
  pub=createPublicKey({key:Buffer.from(p.publicKeySpkiHex,'hex'),format:'der',type:'spki'});
  if(pub.asymmetricKeyType!=='ed25519'||pub.export({format:'der',type:'spki'}).toString('hex')!==p.publicKeySpkiHex)return fail();
 }catch{return fail();}
 let previous=recoveryCustodyGenesis(p.custodianId,p.streamId,p.publicKeySpkiHex),seal='';
 for(let i=0;i<records.length;i++){
  const r=exact(records[i],'body,signature'),b=body(r.body);
  if(b.custodianId!==p.custodianId||b.streamId!==p.streamId||b.revision!==i+1||b.previousDigest!==previous||b.seal===seal||
    typeof r.signature!=='string'||!/^[a-f0-9]{128}$/.test(r.signature)||
    !verify(null,Buffer.from(recoveryCustodySigningMessage(b),'utf8'),pub,Buffer.from(r.signature,'hex')))return fail();
  previous=recoveryCustodyRecordDigest(r);seal=b.seal;
 }
 if(previous!==p.expectedDigest)return fail();
 return Object.freeze({custodianId:p.custodianId,streamId:p.streamId,publicKeySpkiHex:p.publicKeySpkiHex,revision:p.expectedRevision,receiptDigest:previous,seal,execution:'disabled' as const});
}
export function reviewCustodiedPublicationRestore(rawCustodyPin:unknown,rawRecords:unknown,rawWitness:unknown,rawFinalPin:unknown,rows:unknown,evidence:unknown){
 const c=reviewRecoveryCustody(rawCustodyPin,rawRecords);
 const w=exact(snapshotChronologyData(rawWitness),'witnessId,publicKeySpkiHex');
 const p=exact(snapshotChronologyData(rawFinalPin),'checkpoint,inventory');
 const cp=exact(p.checkpoint,'streamId,issuerId,publicKeySpkiHex,expectedRevision,expectedCheckpointDigest');
 if(c.streamId!==cp.streamId||c.revision!==cp.expectedRevision||c.custodianId===cp.issuerId||c.custodianId===w.witnessId||
  c.publicKeySpkiHex===cp.publicKeySpkiHex||c.publicKeySpkiHex===w.publicKeySpkiHex)return fail();
 const r=reviewPublicationRestore(c.seal,w,p,rows,evidence);
 return Object.freeze({...r,status:'custodied-historical-restore-reference-only' as const,custodyReceiptDigest:c.receiptDigest});
}
