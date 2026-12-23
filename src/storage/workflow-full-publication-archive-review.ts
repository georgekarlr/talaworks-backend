// Offline historical publication replay. No I/O, trusted clock, or permit.
import {createHash} from 'node:crypto';
import {reviewCheckpointWitnessArchive,readArchivedCheckpointWitness} from './workflow-checkpoint-witness-archive-review.ts';
import {checkpointGenesis,checkpointSigningMessage,checkpointRecordDigest} from './workflow-checkpoint-lifecycle-review.ts';
import {derivePublicationInventory,reviewPublicationInventory} from './workflow-publication-inventory-review.ts';
import {readJoinedPublicationSnapshot} from './workflow-materialized-checkpoint-review.ts';
import {reviewAuthenticatedCheckpointTrustPinAdvance} from './workflow-checkpoint-witness-review.ts';
import {prepareJoinedCheckpointPublicationAttempt} from './workflow-joined-checkpoint-publication-attempt-review.ts';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
const fail=():never=>{throw Error('PUBLICATION_ARCHIVE_INVALID');};
const sha=(s:string)=>createHash('sha256').update(s,'utf8').digest('hex');
const max=12*1024*1024;
const maxTotal=64*1024*1024;
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
// Copy dense ordinary arrays through own data descriptors only. Proxies
// remain outside the decoded-data contract; no user-supplied array methods.
function dense(raw:unknown,limit:number){
 if(!Array.isArray(raw)||Object.getPrototypeOf(raw)!==Array.prototype)return fail();
 const n=Object.getOwnPropertyDescriptor(raw,'length')?.value;
 if(!Number.isSafeInteger(n)||n<0||n>limit||Reflect.ownKeys(raw).length!==n+1)return fail();
 const out:unknown[]=[];
 for(let i=0;i<n;i++){const d=Object.getOwnPropertyDescriptor(raw,String(i));if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();out.push(d.value);}
 return out;
}
// Bound aggregate raw UTF-8 size before serialization, not only after
// allocating a potentially much larger JSON string. Escaping adds overhead,
// so the exact serialized byte limit is checked as well.
function budgetString(value:string,remaining:number){
 const n=Buffer.byteLength(value,'utf8');
 if(n>remaining)return fail();
 return remaining-n;
}
export function snapshotPublicationArchiveEvidence(raw:unknown){
 const rows=dense(raw,128);let remaining=maxTotal;
 return Object.freeze(rows.map((v,i)=>{
  const r=exact(v,'revision,digest,bytes');
  if(r.revision!==i+1||!hash(r.digest)||typeof r.bytes!=='string'||r.bytes.length===0||r.bytes.length>max||Buffer.byteLength(r.bytes,'utf8')>max)return fail();
  remaining=budgetString(r.bytes,remaining);
  return Object.freeze({revision:r.revision,digest:r.digest,bytes:r.bytes});
 }));
}
function exact(v:unknown,fields:string){
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 const proto=Object.getPrototypeOf(v),keys=fields.split(',');
 if((proto!==null&&proto!==Object.prototype)||Reflect.ownKeys(v).length!==keys.length)return fail();
 const r:Record<string,unknown>=Object.create(null);
 for(const k of keys){const d=Object.getOwnPropertyDescriptor(v,k);if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();r[k]=d.value;}
 return r;
}
function record(raw:unknown){
 if(typeof raw!=='string'||raw.length>262144)return fail();
 const x=JSON.parse(raw);
 if(!Array.isArray(x)||x.length!==3||x[0]!=='checkpoint-record-v1'||typeof x[1]!=='string'||JSON.stringify(x)!==raw)return fail();
 const m=JSON.parse(x[1]);
 if(!Array.isArray(m)||m.length!==2||m[0]!=='checkpoint-signing-v1'||checkpointSigningMessage(m[1])!==x[1])return fail();
 const r={body:m[1],signature:x[2]};
 if(checkpointRecordDigest(r)!==sha(raw))return fail();
 return r;
}
function bytes(raw:unknown){
 const r=exact(raw,'snapshot,inventory,attempts');
 const s=exact(r.snapshot,'bytes,digest');
 if(typeof s.bytes!=='string'||s.bytes.length===0||s.bytes.length>8*1024*1024||Buffer.byteLength(s.bytes,'utf8')>8*1024*1024||!hash(s.digest))return fail();
 const inventory=snapshotChronologyData(r.inventory);
 let remaining=budgetString(s.bytes,max);
 remaining=budgetString(JSON.stringify(inventory),remaining);
 const payloads=dense(r.attempts,512).map(v=>{
  const a=exact(v,'attemptId,proposal,canonicalRecord,evidenceDigest');
  if(!id(a.attemptId)||typeof a.proposal!=='string'||a.proposal.length===0||a.proposal.length>262144||
   typeof a.canonicalRecord!=='string'||a.canonicalRecord.length===0||a.canonicalRecord.length>262144||
   (a.evidenceDigest!=='unknown'&&!hash(a.evidenceDigest)))return fail();
  remaining=budgetString(a.proposal,remaining);
  remaining=budgetString(a.canonicalRecord,remaining);
  return {attemptId:a.attemptId,proposal:a.proposal,canonicalRecord:a.canonicalRecord,evidenceDigest:a.evidenceDigest};
 });
 return {snapshot:{bytes:s.bytes,digest:s.digest},inventory,attempts:payloads};
}
export function publicationArchiveBytes(raw:unknown){
 const b=JSON.stringify(['checkpoint-publication-archive-v1',bytes(raw)]);
 if(Buffer.byteLength(b,'utf8')>max)return fail();
 return b;
}
function decode(raw:unknown,digest:unknown){
 if(typeof raw!=='string'||raw.length>max||Buffer.byteLength(raw,'utf8')>max||sha(raw)!==digest)return fail();
 const d=JSON.parse(raw);
 if(!Array.isArray(d)||d.length!==2||d[0]!=='checkpoint-publication-archive-v1'||publicationArchiveBytes(d[1])!==raw)return fail();
 return bytes(d[1]);
}
// Historical clock is a deterministic point in the intersection of signed
// validity windows, not a claim about when a real commit occurred.
export function reviewFullPublicationArchive(witness:unknown,finalPin:unknown,rawWitnessRows:unknown,rawEvidence:unknown){
 const summary=reviewCheckpointWitnessArchive(witness,finalPin,rawWitnessRows);
 const rows=snapshotChronologyData(rawWitnessRows) as readonly Record<string,unknown>[];
 const p=exact(snapshotChronologyData(finalPin),'checkpoint,inventory'),cp=exact(p.checkpoint,'streamId,issuerId,publicKeySpkiHex,expectedRevision,expectedCheckpointDigest');
 const evidenceRows=snapshotPublicationArchiveEvidence(rawEvidence);
 if(evidenceRows.length!==summary.revision)return fail();
 let pin:unknown={checkpoint:{...cp,expectedRevision:0,expectedCheckpointDigest:checkpointGenesis(cp.streamId,cp.issuerId,cp.publicKeySpkiHex)},inventory:{count:0,headDigest:derivePublicationInventory(cp.streamId,[]).headDigest}};
 let previous:ReturnType<typeof bytes>['snapshot']|null=null;
 const history:ReturnType<typeof record>[]=[];
 let unresolved=0;
 for(let i=0;i<rows.length;i++){
  const r=rows[i],e=evidenceRows[i];
  const a=decode(e.bytes,e.digest),w=readArchivedCheckpointWitness(witness,r.witnessBytes,r.witnessDigest),b=w.body;
  const inv=exact(a.inventory,'events,attempts,records');
  const inventory=reviewPublicationInventory(cp.streamId,{count:r.inventoryCount,headDigest:r.inventoryHead},inv.events,inv.attempts,inv.records);
  const winner=inventory.events.at(-1);
  if(!winner||winner.kind!=='committed'||winner.revision!==i+1)return fail();
  const submitted=inventory.attempts.filter(x=>x.revision===i+1);
  if(a.attempts.length!==submitted.length)return fail();
  const payloads=new Map(a.attempts.map(x=>[x.attemptId,x]));
  if(payloads.size!==submitted.length)return fail();
  const win=payloads.get(winner.attemptId);if(!win)return fail();
  const signed=record(win.canonicalRecord);
  const now=Math.max(signed.body.issuedAt,Number(b.issuedAt));
  if(!Number.isSafeInteger(now)||now>=signed.body.expiresAt||now>=Number(b.expiresAt))return fail();
  const current=readJoinedPublicationSnapshot(a.snapshot,cp.streamId),prior=previous===null?null:readJoinedPublicationSnapshot(previous,cp.streamId);
  history.push(signed);
  // The bounded fixture supports attempts sharing the revision snapshot.
  // Replay every submitted payload, including unresolved competitors.
  for(const m of submitted){
   const payload=payloads.get(m.attemptId);
   if(!payload||sha(payload.proposal)!==m.proposalDigest||sha(payload.canonicalRecord)!==m.recordDigest)return fail();
   const candidate=record(payload.canonicalRecord);
   const historicalTime=m.attemptId===winner.attemptId?now:candidate.body.issuedAt;
   const q=prepareJoinedCheckpointPublicationAttempt({review:{trust:exact(pin,'checkpoint,inventory').checkpoint,registry:current.registry,history:[...history.slice(0,-1),candidate],before:prior?.after??[],after:current.after,now:historicalTime},attemptId:m.attemptId,snapshotGeneration:i+1}).prepared;
   if(payload.proposal!==JSON.stringify(['checkpoint-publication-attempt-v1',q.request])||payload.canonicalRecord!==q.canonicalRecord||
    payload.evidenceDigest!==(m.attemptId===winner.attemptId?q.committedEvidenceDigest:'unknown'))return fail();
  }
  const signature=JSON.parse(w.witnessBytes)[2];
  const result=reviewAuthenticatedCheckpointTrustPinAdvance(witness,{body:b,signature},pin,a.inventory,history,now,{attemptId:winner.attemptId,snapshotGeneration:i+1},a.snapshot,previous,{proposal:win.proposal,canonicalRecord:win.canonicalRecord,evidenceDigest:win.evidenceDigest});
  if(result.witnessDigest!==r.witnessDigest||result.nextPin.checkpoint.expectedCheckpointDigest!==r.digest)return fail();
  pin=result.nextPin;previous=a.snapshot;unresolved=inventory.unresolved.length;
 }
 if(JSON.stringify(snapshotChronologyData(pin))!==JSON.stringify(snapshotChronologyData(finalPin)))return fail();
 return Object.freeze({...summary,status:'historical-publication-archive-reference-only' as const,unresolved});
}
