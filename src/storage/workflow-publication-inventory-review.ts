// Inactive reference-only inventory replay. No I/O, signer or retry authority.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
const fail=():never=>{throw Error('PUBLICATION_INVENTORY_INVALID');};
const digest=(v:unknown)=>createHash('sha256').update(JSON.stringify(v),'utf8').digest('hex');
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
type Attempt=Readonly<{attemptId:string;proposalDigest:string;recordDigest:string;revision:number}>;
type Event=Attempt&Readonly<{kind:'submitted'|'committed'}>;
const attemptKeys=['attemptId','proposalDigest','recordDigest','revision'];
const eventKeys=['kind',...attemptKeys];
function exact(v:unknown,keys:string[]){
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).length!==keys.length||keys.some(k=>!Object.hasOwn(v,k)))return fail();
 return v as Record<string,unknown>;
}
function attempt(v:Record<string,unknown>):Attempt{
 const {attemptId,proposalDigest,recordDigest,revision}=v;
 if(!id(attemptId)||!hash(proposalDigest)||!hash(recordDigest)||typeof revision!=='number'||!Number.isSafeInteger(revision)||revision<1||revision>128)return fail();
 return Object.freeze({attemptId,proposalDigest,recordDigest,revision});
}
function event(v:unknown):Event{
 const row=exact(v,eventKeys);
 if(row.kind!=='submitted'&&row.kind!=='committed')return fail();
 return Object.freeze({kind:row.kind,...attempt(row)});
}
const same=(a:unknown,b:unknown)=>JSON.stringify(snapshotChronologyData(a))===JSON.stringify(snapshotChronologyData(b));
function array(v:unknown):readonly unknown[]{if(!Array.isArray(v)||v.length>512)return fail();return v;}
export function derivePublicationInventory(streamId:unknown,rawEvents:unknown){
 if(!id(streamId))return fail();
 const input=array(snapshotChronologyData(rawEvents));
 let headDigest=digest(['checkpoint-publication-inventory-genesis-v1',streamId]),committedRevision=0;
 const submitted=new Map<string,Attempt>(),committed=new Set<string>(),proposals=new Set<string>();
 const events=input.map((raw,index)=>{
  const e=event(raw),a=attempt(e);
  if(e.revision!==committedRevision+1)return fail();
  if(e.kind==='submitted'){
   if(submitted.has(e.attemptId)||proposals.has(e.proposalDigest))return fail();
   submitted.set(e.attemptId,a);proposals.add(e.proposalDigest);
  }else{
   if(!same(submitted.get(e.attemptId)??null,a)||committed.has(e.attemptId))return fail();
   committed.add(e.attemptId);committedRevision=e.revision;
  }
  const ordinal=index+1,previousDigest=headDigest;
  headDigest=digest(['checkpoint-publication-inventory-step-v1',streamId,ordinal,previousDigest,e.kind,e.attemptId,e.proposalDigest,e.recordDigest,e.revision]);
  return Object.freeze({...e,ordinal,previousDigest,eventDigest:headDigest});
 });
 const attempts=Array.from(submitted.values()).sort((a,b)=>a.attemptId<b.attemptId?-1:a.attemptId>b.attemptId?1:0);
 const records=attempts.filter(a=>committed.has(a.attemptId));
 const unresolved=attempts.filter(a=>!committed.has(a.attemptId));
 return Object.freeze({streamId,count:events.length,headDigest,committedRevision,events:Object.freeze(events),attempts:Object.freeze(attempts),records:Object.freeze(records),unresolved:Object.freeze(unresolved)});
}
// The expected count/head must originate independently of the readback.
// A matching self-supplied commitment cannot prove inventory completeness.
export function reviewPublicationInventory(streamId:unknown,rawPin:unknown,rawRows:unknown,rawAttempts:unknown,rawRecords:unknown){
 const pin=exact(snapshotChronologyData(rawPin),['count','headDigest']);
 if(typeof pin.count!=='number'||!Number.isSafeInteger(pin.count)||pin.count<0||pin.count>512||!hash(pin.headDigest))return fail();
 const rows=array(snapshotChronologyData(rawRows));
 const input=rows.map(raw=>{const row=exact(raw,[...eventKeys,'ordinal','previousDigest','eventDigest']);return {kind:row.kind,...attempt(row)};});
 const result=derivePublicationInventory(streamId,input);
 if(pin.count!==result.count||pin.headDigest!==result.headDigest||!same(rows,result.events))return fail();
 const projection=(raw:unknown)=>array(snapshotChronologyData(raw)).map(v=>attempt(exact(v,attemptKeys))).sort((a,b)=>a.attemptId<b.attemptId?-1:a.attemptId>b.attemptId?1:0);
 if(!same(projection(rawAttempts),result.attempts)||!same(projection(rawRecords),result.records))return fail();
 return result;
}
