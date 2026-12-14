// Inactive candidate review, not publication, durable CAS or a signing port.
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewRegistryCoverage} from './workflow-registry-coverage-review.ts';
import {namespaceIssuanceCheckpoint,reviewNamespaceIssuanceBindings} from './workflow-namespace-issuance-review.ts';
import {checkpointGenesis,checkpointRecordDigest,checkpointSigningMessage,reviewCheckpointLifecycle} from './workflow-checkpoint-lifecycle-review.ts';
const fail=():never=>{throw Error('HISTORICAL_CHECKPOINT_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
type Ref=Readonly<Record<string,unknown>>;
function record(v:unknown):Ref{if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v as Ref;}
function exact(v:unknown,fields:string){const r=record(v),keys=fields.split(',');if(Object.keys(r).length!==keys.length||keys.some(k=>!Object.hasOwn(r,k)))return fail();return r;}
function array(v:unknown,limit:number):readonly unknown[]{if(!Array.isArray(v)||v.length>limit)return fail();return v;}
// Inputs have already been normalized to sorted, immutable decoded data.
const same=(a:unknown,b:unknown)=>JSON.stringify(a)===JSON.stringify(b);
function prefix(old:readonly unknown[],next:readonly unknown[]){if(old.length>next.length||old.some((v,i)=>!same(v,next[i])))return fail();}
function keyed(values:readonly unknown[],key:(r:Ref)=>unknown){
 const m=new Map<string,Ref>();for(const value of values){const r=record(value),k=key(r);if(typeof k!=='string'||m.has(k))return fail();m.set(k,r);}return m;
}
function rows(s:Ref,lane:'pairedAttempts'|'namespaceAttempts'){
 return keyed(array(s[lane],256),r=>record(r.request).attemptId);
}
function readHandoff(raw:unknown,commitCount:number){
 const h=exact(raw,'metadata,history,positions'),history=array(h.history,128),positions=array(h.positions,128);
 if(positions.length!==history.length)return fail();let last=0;
 for(const p of positions){if(typeof p!=='number'||!Number.isSafeInteger(p)||p<last||p>commitCount)return fail();last=p;}
 return {metadata:h.metadata,history,positions};
}
function preserve(old:Ref,next:Ref){
 const a=record(old.chronology),b=record(next.chronology),previous=array(a.commits,512),current=array(b.commits,512);
 if(old.namespaceId!==next.namespaceId||a.namespaceDigest!==b.namespaceDigest||a.membershipRevision!==b.membershipRevision)return fail();
 // Coverage validates all projections against commits and fixed membership.
 prefix(previous,current);
 for(const lane of ['pairedAttempts','namespaceAttempts'] as const){
  const older=rows(old,lane),newer=rows(next,lane);
  for(const [key,x] of older){const y=newer.get(key);if(!y||!same(x.request,y.request))return fail();prefix(array(x.observations,128),array(y.observations,128));}
  for(const [key,y] of newer){const x=older.get(key);
   if(y.handoff===null){if(x&&x.handoff!==null)return fail();continue;}
   const h=readHandoff(y.handoff,current.length),prior=x&&x.handoff!==null?readHandoff(x.handoff,previous.length):null;
   if(prior){if(!same(prior.metadata,h.metadata))return fail();prefix(prior.history,h.history);prefix(prior.positions,h.positions);}
   // A newly observed handoff entry cannot be inserted into the already
   // checkpointed ordinal range. Equality means after the last old commit,
   // not proof of actual wall-clock time or provider transmission.
   for(const p of h.positions.slice(prior?.positions.length??0))if(typeof p!=='number'||p<previous.length)return fail();
  }
 }
}
function snapshotSet(streamId:unknown,registry:readonly unknown[],raw:unknown){
 const entries=array(raw,128).map(v=>{const e=exact(v,'projection,joinedDigest');if(!hash(e.joinedDigest))return fail();return {projection:record(e.projection),joinedDigest:e.joinedDigest};});
 const byNamespace=keyed(entries.map(e=>e.projection),s=>record(s.chronology).namespaceDigest);
 const joined=new Map(entries.map(e=>[record(e.projection.chronology).namespaceDigest,e.joinedDigest]));
 const coverage=reviewRegistryCoverage(streamId,registry,entries.map(e=>e.projection));
 const manifests=coverage.manifests.map(m=>{const joinedDigest=joined.get(m.namespaceDigest);if(!joinedDigest)return fail();return Object.freeze({...m,joinedDigest});});
 return {byNamespace,coverage,manifests};
}
// Recheck each namespace lane against its full lifecycle and exact commits.
// The registry coverage layer alone cannot validate transport positions or
// prove that issued/close references have matching prior observations.
function reviewNamespaceLanes(set:ReturnType<typeof snapshotSet>){
 for(const s of set.byNamespace.values()){
  const j=record(s.chronology),head=record(j.checkpoint).headDigest;
  const r=reviewNamespaceIssuanceBindings({chronology:j,attempts:s.namespaceAttempts,
   checkpoint:namespaceIssuanceCheckpoint(head,s.namespaceAttempts)});
  if(r.chronologyHead!==head)return fail();
 }
}
// Review one proposed next signed revision against a separately pinned
// predecessor. Historical signature chain verified, immediate prior snapshot
// reconciled exactly. joinedDigest is supplied here; full joined replay and
// authenticated trust/clock acquisition are mandatory outside this module.
export function reviewHistoricalCheckpointPublication(raw:unknown){
 const d=exact(snapshotChronologyData(raw),'trust,registry,history,before,after,now');
 const t=exact(d.trust,'streamId,issuerId,publicKeySpkiHex,expectedRevision,expectedCheckpointDigest');
 if(!id(t.streamId)||!id(t.issuerId)||!hash(t.expectedCheckpointDigest)||typeof t.expectedRevision!=='number'||!Number.isSafeInteger(t.expectedRevision)||t.expectedRevision<0||t.expectedRevision>=128)return fail();
 const registry=array(d.registry,4096),history=array(d.history,128),revision=t.expectedRevision;
 if(history.length!==revision+1)return fail();
 const candidate=history[revision],candidateDigest=checkpointRecordDigest(candidate);
 let priorCount=0,priorBody:Ref|null=null;
 if(revision===0){if(t.expectedCheckpointDigest!==checkpointGenesis(t.streamId,t.issuerId,t.publicKeySpkiHex))return fail();}
 else{
  const prior=history[revision-1];if(checkpointRecordDigest(prior)!==t.expectedCheckpointDigest)return fail();
  priorBody=record(record(prior).body);const n=priorBody.registryCount;
  if(typeof n!=='number'||!Number.isSafeInteger(n)||n<0||n>registry.length)return fail();priorCount=n;
 }
 const before=snapshotSet(t.streamId,registry.slice(0,priorCount),d.before),after=snapshotSet(t.streamId,registry,d.after);
 if(priorBody){if(priorBody.registryHead!==before.coverage.registryHead||checkpointSigningMessage(priorBody)!==checkpointSigningMessage({...priorBody,namespaces:before.manifests}))return fail();}
 else if(before.byNamespace.size!==0)return fail();
 const verified=reviewCheckpointLifecycle({...t,expectedRevision:revision+1,expectedCheckpointDigest:candidateDigest},registry,history,after.manifests,d.now);
 for(const [namespace,s] of before.byNamespace){const next=after.byNamespace.get(namespace);if(!next)return fail();preserve(s,next);}
 // Also validate position bounds in newly introduced namespaces.
 for(const [namespace,s] of after.byNamespace)if(!before.byNamespace.has(namespace)){
  const count=array(record(s.chronology).commits,512).length;
  for(const lane of ['pairedAttempts','namespaceAttempts'] as const)for(const y of rows(s,lane).values())if(y.handoff!==null)readHandoff(y.handoff,count);
 }
 reviewNamespaceLanes(before);reviewNamespaceLanes(after);
 return Object.freeze({status:'publication-candidate-references-only' as const,execution:'disabled' as const,streamId:t.streamId,
  expectedRevision:revision,expectedCheckpointDigest:t.expectedCheckpointDigest,candidateRevision:verified.revision,candidateDigest,
  candidateSigningMessage:checkpointSigningMessage(record(candidate).body),registryCount:verified.registryCount,registryHead:verified.registryHead,expiresAt:verified.expiresAt});
}
