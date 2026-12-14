// Inactive per-namespace chronology review. Not durable state or authority.
import {createHash} from 'node:crypto';
const fail=():never=>{throw Error('COMMIT_CHRONOLOGY_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const positive=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
// Only decoded ordinary data. Proxies are outside this contract.
export function snapshotChronologyData<T>(raw:T):T{
 let budget=131072,chars=8*1024*1024;
 function copy(v:unknown,depth:number):unknown{
  if(--budget<0||depth>12)return fail();
  if(v===null||typeof v==='boolean')return v;
  if(typeof v==='string'){chars-=v.length;return chars>=0&&v.length<=8192?v:fail();}
  if(typeof v==='number')return Number.isSafeInteger(v)?v:fail();
  if(!v||typeof v!=='object')return fail();
  const keys=Reflect.ownKeys(v),proto=Object.getPrototypeOf(v);
  function value(k:string){const d=Object.getOwnPropertyDescriptor(v,k);if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();return copy(d.value,depth+1);}
  if(Array.isArray(v)){
   const len=Object.getOwnPropertyDescriptor(v,'length')?.value;
   if(proto!==Array.prototype||!Number.isSafeInteger(len)||len<0||len>8192||keys.length!==len+1)return fail();
   return Object.freeze(Array.from({length:len},(_,i)=>value(String(i))));
  }
  if((proto!==null&&proto!==Object.prototype)||keys.length>64||keys.some(k=>typeof k!=='string'||!/^[a-zA-Z][a-zA-Z0-9]{0,127}$/.test(k)))return fail();
  const out:Record<string,unknown>=Object.create(null);
  for(const k of (keys as string[]).sort())out[k]=value(k);
  return Object.freeze(out);
 }
 return copy(raw,0) as T;
}
function record(raw:unknown){if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();return raw as Record<string,unknown>;}
function exact(raw:unknown,fields:string){const r=record(raw),keys=fields.split(',');if(Object.keys(r).length!==keys.length||keys.some(k=>!Object.hasOwn(r,k)))return fail();return r;}
const list=(v:unknown,max:number):readonly unknown[]=>Array.isArray(v)&&v.length<=max?v:fail();
const ops:Readonly<Record<string,'namespace'|'part-token'|'writer'>>=Object.freeze({b2_authorize_account:'namespace',b2_get_upload_url:'namespace',b2_get_upload_part_url:'part-token',b2_upload_file:'writer',b2_start_large_file:'writer',b2_upload_part:'writer',b2_finish_large_file:'writer',b2_cancel_large_file:'writer',b2_delete_file_version:'writer'});
// Genesis pins the entire supplied membership, including empty journals.
// Revision/identity provenance and checkpoint freshness are external.
function genesis(namespaceDigest:unknown,revision:unknown,members:readonly unknown[]){
 if(!hash(namespaceDigest)||!positive(revision))return fail();
 const map=new Map<string,string>();
 for(const raw of members){const m=exact(raw,'objectId,identityDigest');if(!id(m.objectId)||!hash(m.identityDigest)||map.has(m.objectId))return fail();map.set(m.objectId,m.identityDigest);}
 const ordered=[...map].sort(([a],[b])=>a<b?-1:a>b?1:0);
 return {members:map,digest:sha(['commit-chronology-genesis-v1',namespaceDigest,revision,ordered])};
}
export function chronologyGenesis(namespaceDigest:unknown,revision:unknown,members:unknown){return genesis(namespaceDigest,revision,list(snapshotChronologyData(members),128)).digest;}
// Each commit references exact decoded projections, not only counters.
// No commit ID allocation, timestamp, cryptographic signature or permit.
export function chronologyCommitDigest(raw:unknown){
 const c=exact(snapshotChronologyData(raw),'commitId,ordinal,previousDigest,namespaceEvent,objectId,objectEvent');
 if(!id(c.commitId)||!positive(c.ordinal)||c.ordinal>8192||!hash(c.previousDigest)||
 (c.namespaceEvent===null&&c.objectEvent===null)||(c.objectEvent===null?c.objectId!==null:!id(c.objectId)))return fail();
 if(c.namespaceEvent!==null)record(c.namespaceEvent);if(c.objectEvent!==null)record(c.objectEvent);
 return sha(['commit-chronology-step-v1',c.commitId,c.ordinal,c.previousDigest,c.namespaceEvent,c.objectId,c.objectEvent]);
}
// This verifies projection coverage/order only. The wrapper must also replay
// the full joined models. It does not validate provider outcomes or attempts.
export function reviewCommitChronology(raw:unknown){
 const input=exact(snapshotChronologyData(raw),'namespaceDigest,membershipRevision,members,namespaceEvents,objects,commits,checkpoint');
 const ns=list(input.namespaceEvents,4096),objects=list(input.objects,128),commits=list(input.commits,8192);
 const g=genesis(input.namespaceDigest,input.membershipRevision,list(input.members,128));
 const checkpoint=exact(input.checkpoint,'commitCount,headDigest');
 if(checkpoint.commitCount!==commits.length||!hash(checkpoint.headDigest)||objects.length!==g.members.size)return fail();
 const journals=new Map<string,{events:readonly unknown[];cursor:number}>();let total=ns.length;
 for(const rawObject of objects){const o=exact(rawObject,'objectId,identityDigest,events');if(!id(o.objectId)||g.members.get(o.objectId)!==o.identityDigest||journals.has(o.objectId))return fail();
  const events=list(o.events,4096);total+=events.length;if(total>8192)return fail();journals.set(o.objectId,{events,cursor:0});}
 const commitIds=new Set<string>(),recordIds=new Set<string>(),fenceIds=new Set<string>();
 const nodes=new Map<string,{lane:'namespace'|'part-token'|'writer';objectId:string|null}>();
 let previous=g.digest,cursor=0,barrier=false,paired=0,namespaceOnly=0,objectOnly=0;
 for(let i=0;i<commits.length;i++){
  const c=exact(commits[i],'commitId,ordinal,previousDigest,namespaceEvent,objectId,objectEvent');
  if(!id(c.commitId)||commitIds.has(c.commitId)||c.ordinal!==i+1||c.previousDigest!==previous)return fail();commitIds.add(c.commitId);
  const n=c.namespaceEvent===null?null:record(c.namespaceEvent),o=c.objectEvent===null?null:record(c.objectEvent);
  if(!n&&!o)return fail();
  if(n){if(cursor>=ns.length||JSON.stringify(n)!==JSON.stringify(ns[cursor++])||n.namespaceDigest!==input.namespaceDigest||n.sequence!==cursor||n.epoch!==(barrier?2:1))return fail();}
  if(o){if(!id(c.objectId))return fail();const j=journals.get(c.objectId);if(!j||j.cursor>=j.events.length||JSON.stringify(o)!==JSON.stringify(j.events[j.cursor++])||o.sequence!==j.cursor)return fail();}
  else if(c.objectId!==null)return fail();
  if(!n){ // An object-only begin-fence follows the namespace barrier.
   if(!o||o.kind!=='begin-fence'||!barrier||!id(o.fenceId)||recordIds.has(o.fenceId)||fenceIds.has(o.fenceId))return fail();fenceIds.add(o.fenceId);objectOnly++;
  }else{
   let lane:'namespace'|'part-token'|'writer'='namespace',target:string|null=null;
   if(n.kind==='register-key'||n.kind==='begin-barrier'){
    const ref=n.kind==='register-key'?n.keyRef:n.barrierId;if(barrier||!id(ref)||recordIds.has(ref)||fenceIds.has(ref))return fail();recordIds.add(ref);
    if(n.kind==='begin-barrier')barrier=true;
   }else if(n.kind==='retire-key'){
    if(!id(n.keyRef)||!recordIds.has(n.keyRef))return fail();
   }else{
    if(!id(n.recordId)||!hash(n.requestDigest))return fail();
    if(n.kind==='admit'){
     if(barrier||recordIds.has(n.recordId)||fenceIds.has(n.recordId)||typeof n.operation!=='string'||!Object.hasOwn(ops,n.operation))return fail();
     lane=ops[n.operation];if(lane==='namespace'){if(n.objectId!==null)return fail();}else{if(!id(n.objectId)||!journals.has(n.objectId))return fail();target=n.objectId;}
     recordIds.add(n.recordId);nodes.set(n.recordId,{lane,objectId:target});
    }else{const node=nodes.get(n.recordId);if(!node||!['dispatch','uncertain','issued','close','never-dispatched'].includes(String(n.kind))||n.kind==='dispatch'&&barrier)return fail();lane=node.lane;target=node.objectId;}
   }
   const needsPair=lane!=='namespace'&&n.kind!=='issued';
   if(needsPair){if(!o||target!==c.objectId||o.operationId!==n.recordId||o.requestDigest!==n.requestDigest||o.kind!==(n.kind==='close'?'conclude':n.kind))return fail();paired++;}
   else{if(o||n.kind==='issued'&&lane==='writer')return fail();namespaceOnly++;}
  }
  previous=chronologyCommitDigest(c);
 }
 if(cursor!==ns.length||[...journals.values()].some(j=>j.cursor!==j.events.length)||previous!==checkpoint.headDigest)return fail();
 return Object.freeze({status:'projection-consistent-only' as const,execution:'disabled' as const,headDigest:previous,commitCount:commits.length,paired,namespaceOnly,objectOnly});
}
