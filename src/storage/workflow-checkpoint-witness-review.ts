// Inactive witness verification contract. No signing, I/O, clock acquisition,
// external custody, operational authorization or database access.
import {createHash,createPublicKey,verify} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewAnchoredCheckpointTrustPinAdvance} from './workflow-anchored-checkpoint-review.ts';
const fail=():never=>{throw Error('CHECKPOINT_WITNESS_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const key=(v:unknown):v is string=>typeof v==='string'&&/^302a300506032b6570032100[a-f0-9]{64}$/.test(v);
const count=(v:unknown,max:number):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0&&v<=max;
const time=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const keys=fields.split(',');
 if(Object.keys(raw).length!==keys.length||keys.some(k=>!Object.hasOwn(raw,k)))return fail();
 return raw as Record<string,unknown>;
}
function body(raw:unknown){
 const b=exact(snapshotChronologyData(raw),'witnessId,streamId,issuerId,expectedRevision,expectedCheckpointDigest,expectedInventoryCount,expectedInventoryHead,nextRevision,nextCheckpointDigest,nextInventoryCount,nextInventoryHead,proposalDigest,snapshotDigest,previousSnapshotDigest,issuedAt,expiresAt');
 if(!id(b.witnessId)||!id(b.streamId)||!id(b.issuerId)||b.witnessId===b.issuerId||
 !count(b.expectedRevision,127)||!count(b.nextRevision,128)||b.nextRevision!==b.expectedRevision+1||
 !count(b.expectedInventoryCount,512)||!count(b.nextInventoryCount,512)||b.nextInventoryCount<b.expectedInventoryCount+2||
 !hash(b.expectedCheckpointDigest)||!hash(b.nextCheckpointDigest)||!hash(b.expectedInventoryHead)||!hash(b.nextInventoryHead)||
 !hash(b.proposalDigest)||!hash(b.snapshotDigest)||(b.expectedRevision===0?b.previousSnapshotDigest!==null:!hash(b.previousSnapshotDigest))||
 !time(b.issuedAt)||!time(b.expiresAt)||b.expiresAt<=b.issuedAt||b.expiresAt-b.issuedAt>30000)return fail();
 return Object.freeze(b);
}
// Canonical domain-separated bytes for independent signers and verification.
export function checkpointWitnessSigningMessage(raw:unknown){return JSON.stringify(['checkpoint-inventory-witness-v1',body(raw)]);}
// Historical signature authentication alone does not prove freshness or authorize advancement.
export function authenticateCheckpointWitness(rawWitnessPin:unknown,rawAttestation:unknown){
 const w=exact(snapshotChronologyData(rawWitnessPin),'witnessId,publicKeySpkiHex');
 const a=exact(snapshotChronologyData(rawAttestation),'body,signature'),b=body(a.body);
 if(!id(w.witnessId)||!key(w.publicKeySpkiHex)||b.witnessId!==w.witnessId||
 typeof a.signature!=='string'||!/^[a-f0-9]{128}$/.test(a.signature))return fail();
 const message=checkpointWitnessSigningMessage(b);
 try{
  const pub=createPublicKey({key:Buffer.from(w.publicKeySpkiHex,'hex'),format:'der',type:'spki'});
  if(pub.asymmetricKeyType!=='ed25519'||pub.export({format:'der',type:'spki'}).toString('hex')!==w.publicKeySpkiHex||
   !verify(null,Buffer.from(message,'utf8'),pub,Buffer.from(a.signature,'hex')))return fail();
 }catch{return fail();}
 const witnessBytes=JSON.stringify(['checkpoint-inventory-witness-record-v1',message,a.signature]);
 const witnessDigest=createHash('sha256').update(witnessBytes,'utf8').digest('hex');
 return Object.freeze({body:b,witnessBytes,witnessDigest});
}
type Args=Parameters<typeof reviewAnchoredCheckpointTrustPinAdvance>;
export function reviewAuthenticatedCheckpointTrustPinAdvance(rawWitnessPin:unknown,rawAttestation:unknown,rawPin:Args[0],rawReadback:Args[2],
 history:Args[3],now:Args[4],attempt:Args[5],current:Args[6],previous:Args[7],receipt:Args[8]){
 const w=exact(snapshotChronologyData(rawWitnessPin),'witnessId,publicKeySpkiHex');
 const authenticated=authenticateCheckpointWitness(w,rawAttestation),b=authenticated.body;
 if(!time(now)||typeof b.issuedAt!=='number'||typeof b.expiresAt!=='number'||now<b.issuedAt||now>=b.expiresAt)return fail();
 const p=reviewAnchoredCheckpointTrustPinAdvance(rawPin,{count:b.nextInventoryCount,headDigest:b.nextInventoryHead},rawReadback,history,now,attempt,current,previous,receipt);
 const old=p.expectedPin,next=p.nextPin;
 if(w.publicKeySpkiHex===old.checkpoint.publicKeySpkiHex||b.streamId!==old.checkpoint.streamId||b.issuerId!==old.checkpoint.issuerId||
 b.expectedRevision!==old.checkpoint.expectedRevision||b.expectedCheckpointDigest!==old.checkpoint.expectedCheckpointDigest||
 b.expectedInventoryCount!==old.inventory.count||b.expectedInventoryHead!==old.inventory.headDigest||
 b.nextRevision!==next.checkpoint.expectedRevision||b.nextCheckpointDigest!==next.checkpoint.expectedCheckpointDigest||
 b.nextInventoryCount!==next.inventory.count||b.nextInventoryHead!==next.inventory.headDigest||
 b.proposalDigest!==p.proposalDigest||b.snapshotDigest!==current.digest||b.previousSnapshotDigest!==(previous?.digest??null))return fail();
 return Object.freeze({...p,status:'authenticated-pin-advance-reference-only' as const,witnessDigest:authenticated.witnessDigest,witnessBytes:authenticated.witnessBytes});
}
