// Inactive materialized snapshot review. No I/O, issuer or publication authority.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {joinedPublicationSnapshotBytes} from './workflow-joined-checkpoint-publication-attempt-review.ts';
import {reviewCheckpointTrustPinAdvance} from './workflow-checkpoint-trust-pin-review.ts';
import type {reviewJoinedHistoricalCheckpointPublication} from './workflow-checkpoint-coverage-review.ts';
type Review=Parameters<typeof reviewJoinedHistoricalCheckpointPublication>[0];
type Materialized=Readonly<{bytes:string;digest:string}>;
const fail=():never=>{throw Error('MATERIALIZED_CHECKPOINT_SNAPSHOT_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const maxBytes=8*1024*1024;
function exact(raw:unknown,fields:readonly string[]){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const proto=Object.getPrototypeOf(raw);
 if((proto!==null&&proto!==Object.prototype)||Reflect.ownKeys(raw).length!==fields.length)return fail();
 const out:Record<string,unknown>=Object.create(null);
 for(const key of fields){
  const d=Object.getOwnPropertyDescriptor(raw,key);
  if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();
  out[key]=d.value;
 }
 return out;
}
// Verify canonical bytes, not a reserialized database JSON value.
// Full lane, registry and signature review remains the responsibility of
// the composed advancement function below.
export function readJoinedPublicationSnapshot(raw:unknown,streamId:unknown){
 const m=exact(raw,['bytes','digest']);
 if(!id(streamId)||typeof m.bytes!=='string'||m.bytes.length===0||m.bytes.length>maxBytes||
  Buffer.byteLength(m.bytes,'utf8')>maxBytes||!hash(m.digest)||
  createHash('sha256').update(m.bytes,'utf8').digest('hex')!==m.digest)return fail();
 let decoded:unknown;
 try{decoded=JSON.parse(m.bytes);}catch{return fail();}
 if(!Array.isArray(decoded)||decoded.length!==2||decoded[0]!=='joined-publication-snapshot-v1')return fail();
 const body=exact(snapshotChronologyData(decoded[1]),['streamId','registry','after']);
 if(body.streamId!==streamId||!Array.isArray(body.registry)||body.registry.length>4096||
  !Array.isArray(body.after)||body.after.length>128||
  joinedPublicationSnapshotBytes(streamId,body.registry,body.after)!==m.bytes)return fail();
 return Object.freeze({streamId,registry:body.registry as readonly unknown[],after:body.after as Review['after'],digest:m.digest});
}
// The predecessor materialization is checked against the pinned signed
// record and the candidate's exact registry prefix. Its digest alone is
// not an independent authenticity or provenance guarantee.
export function reviewMaterializedCheckpointTrustPinAdvance(rawPin:unknown,history:unknown,now:unknown,attempt:unknown,
 current:Materialized,previous:Materialized|null,readback:unknown){
 const pin=exact(snapshotChronologyData(rawPin),['streamId','issuerId','publicKeySpkiHex','expectedRevision','expectedCheckpointDigest']);
 if(typeof pin.expectedRevision!=='number'||!Number.isSafeInteger(pin.expectedRevision)||pin.expectedRevision<0||pin.expectedRevision>=128)return fail();
 // This inactive materialized fixture protocol registers generation n for
 // checkpoint revision n. Do not generalize to production allocation.
 const a=exact(snapshotChronologyData(attempt),['attemptId','snapshotGeneration']);
 if(a.snapshotGeneration!==pin.expectedRevision+1)return fail();
 if((pin.expectedRevision===0)!==(previous===null))return fail();
 const next=readJoinedPublicationSnapshot(current,pin.streamId);
 const prior=previous===null?null:readJoinedPublicationSnapshot(previous,pin.streamId);
 if(prior&&(prior.registry.length>next.registry.length||
  prior.registry.some((entry,i)=>JSON.stringify(entry)!==JSON.stringify(next.registry[i]))))return fail();
 return reviewCheckpointTrustPinAdvance(pin,{registry:next.registry,history,before:prior?.after??[],after:next.after,now},a,readback);
}
