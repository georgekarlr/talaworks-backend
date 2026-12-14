// Inactive evidence reference review only. Digests are NOT authenticated proof.
// No signer, authorization, provider, persistence or cleanup execution port.
import {createHash} from 'node:crypto';
import {reviewFencingJournal} from './workflow-writer-fencing-model.ts';
import {fencingReviewHead,type resolveFencingIdentity} from './workflow-writer-fencing-transaction.ts';
type Identity=ReturnType<typeof resolveFencingIdentity>;
const fail=():never=>{throw Error('WRITER_FENCE_EVIDENCE_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const seq=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0&&v<=4096;
const time=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys.split(',').sort().join(','))return fail();
 return raw as Record<string,unknown>;
}
const roles=['d2-applicant','d2-output','d3-workflow','maintenance'] as const;
const classes=['upload-token','single-upload','multipart-start','multipart-part','multipart-finish','multipart-cancel','delete-version'] as const;
// Minimum review inventory, not a certification of complete deployed coverage.
export const WRITER_COVERAGE_DOMAINS=Object.freeze(['d2-applicant','d2-output','d3-workflow','maintenance','older-runtimes','historical-inflight','provider-credentials','upload-token-namespace','external-writers','provider-background','physical-aliases','durable-fence'] as const);
const closureKeys='identityDigest,operationId,requestDigest,role,operationClass,admittedSequence,dispatchSequence,closureSequence,kind,proof';
// Syntactic reference builder. Provider acknowledgements alone cannot close
// a dispatched operation. Token issuance requires additional lifecycle refs.
export function writerClosureReference(raw:unknown):string{
 const r=exact(raw,closureKeys);
 if(!hash(r.identityDigest)||!id(r.operationId)||!hash(r.requestDigest)||!roles.includes(r.role as typeof roles[number])||!classes.includes(r.operationClass as typeof classes[number])||!seq(r.admittedSequence)||!seq(r.closureSequence)||r.closureSequence<=r.admittedSequence)return fail();
 let proof:readonly unknown[];
 if(r.kind==='never-dispatched'){
  const p=exact(r.proof,'admissionRevocationDigest,dispatchExclusionDigest');
  if(r.dispatchSequence!==null||!hash(p.admissionRevocationDigest)||!hash(p.dispatchExclusionDigest))return fail();
  proof=[p.admissionRevocationDigest,p.dispatchExclusionDigest];
 }else if(r.kind==='conclude'){
  if(!seq(r.dispatchSequence)||r.dispatchSequence<=r.admittedSequence||r.dispatchSequence>=r.closureSequence)return fail();
  if(r.operationClass==='upload-token'){
   const p=exact(r.proof,'providerOutcomeDigest,inflightDrainDigest,tokenInventoryDigest,tokenUnusableDigest,descendantDrainDigest');
   if(!hash(p.providerOutcomeDigest)||!hash(p.inflightDrainDigest)||!hash(p.tokenInventoryDigest)||!hash(p.tokenUnusableDigest)||!hash(p.descendantDrainDigest))return fail();
   proof=[p.providerOutcomeDigest,p.inflightDrainDigest,p.tokenInventoryDigest,p.tokenUnusableDigest,p.descendantDrainDigest];
  }else{
   const p=exact(r.proof,'providerOutcomeDigest,inflightDrainDigest');
   if(!hash(p.providerOutcomeDigest)||!hash(p.inflightDrainDigest))return fail();
   proof=[p.providerOutcomeDigest,p.inflightDrainDigest];
  }
 }else return fail();
 return sha(['writer-closure-reference-v1',r.identityDigest,r.operationId,r.requestDigest,r.role,r.operationClass,r.admittedSequence,r.dispatchSequence,r.closureSequence,r.kind,proof]);
}
// All inputs are synthetic or future trusted records read under the same
// transaction. Never turn this structural review into an attestation decision.
export function reviewClosingEvidence(i:Identity,events:readonly unknown[],closures:readonly unknown[],coverage:unknown,now:number,requiredUntil:number){
 if(!time(now)||!time(requiredUntil)||requiredUntil<=now||!Array.isArray(closures)||closures.length>4096)return fail();
 const head=fencingReviewHead(i,events),identityDigest=fencingReviewHead(i,[]).journalDigest;
 const journal=reviewFencingJournal(i.scope,events);
 if(journal.state!=='closing'||journal.outstanding!==0||!journal.fence||i.reservationKind!=='workflow')return fail();
 const admits=new Map<unknown,Record<string,unknown>>(),dispatches=new Map<unknown,Record<string,unknown>>(),closed=new Map<unknown,Record<string,unknown>>();
 for(const raw of events){
  const e=raw as Record<string,unknown>;
  if(e.kind==='admit')admits.set(e.operationId,e);
  if(e.kind==='dispatch')dispatches.set(e.operationId,e);
  if(e.kind==='conclude'||e.kind==='never-dispatched')closed.set(e.operationId,e);
 }
 if(closures.length!==closed.size||closed.size!==admits.size)return fail();
 const seen=new Set<unknown>();
 for(const raw of closures){
  const r=exact(raw,closureKeys),digest=writerClosureReference(r),a=admits.get(r.operationId),d=dispatches.get(r.operationId),c=closed.get(r.operationId);
  if(seen.has(r.operationId)||!a||!c||r.identityDigest!==identityDigest||r.role!==a.role||r.operationClass!==a.operationClass||r.requestDigest!==a.requestDigest||r.admittedSequence!==a.sequence||r.dispatchSequence!==(d?.sequence??null)||r.closureSequence!==c.sequence||r.kind!==c.kind||digest!==c.evidenceDigest)return fail();
  seen.add(r.operationId);
 }
 const v=exact(coverage,'identityDigest,journalDigest,fenceId,jobId,actorId,sessionId,reviewedAt,validThrough,inventoryDigest,domains');
 const f=journal.fence;
 if(v.identityDigest!==identityDigest||v.journalDigest!==head.journalDigest||v.fenceId!==f.fenceId||v.jobId!==f.jobId||v.actorId!==f.actorId||v.sessionId!==f.sessionId||!time(v.reviewedAt)||v.reviewedAt>now||now-v.reviewedAt>30000||!time(v.validThrough)||v.validThrough<requiredUntil||!hash(v.inventoryDigest))return fail();
 const domains=exact(v.domains,WRITER_COVERAGE_DOMAINS.join(','));
 const refs=WRITER_COVERAGE_DOMAINS.map(k=>{if(!hash(domains[k]))return fail();return [k,domains[k]];});
 const coverageDigest=sha(['writer-coverage-reference-v1',identityDigest,head.journalDigest,f.fenceId,f.jobId,f.actorId,f.sessionId,v.reviewedAt,v.validThrough,v.inventoryDigest,refs]);
 // Deliberately no ready/verified/attest boolean or provider permission.
 return Object.freeze({status:'references-consistent-only' as const,coverageDigest,head});
}
