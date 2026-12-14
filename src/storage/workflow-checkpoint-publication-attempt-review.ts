// Inactive publication references. No issuer, database adapter or retry permission.
import {createHash} from 'node:crypto';
import {reviewBoundAdmissionOutcome} from './workflow-admission-outcome-review.ts';
const fail=():never=>{throw Error('CHECKPOINT_PUBLICATION_ATTEMPT_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const count=(v:unknown,max:number):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0&&v<=max;
const time=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const keys=fields.split(','),own=Reflect.ownKeys(raw),proto=Object.getPrototypeOf(raw);
 if((proto!==null&&proto!==Object.prototype)||own.length!==keys.length)return fail();
 const r:Record<string,unknown>=Object.create(null);
 for(const k of keys){const d=Object.getOwnPropertyDescriptor(raw,k);if(!d?.enumerable||!Object.hasOwn(d,'value'))return fail();r[k]=d.value;}
 return r;
}
// Accepts the result of full signed candidate review, not a raw authority.
// The joined wrapper must run that review before constructing this envelope.
export function prepareCheckpointPublicationAttempt(raw:unknown){
 const x=exact(raw,'attemptId,candidate,signature,snapshotGeneration,snapshotDigest');
 const c=exact(x.candidate,'status,execution,streamId,expectedRevision,expectedCheckpointDigest,candidateRevision,candidateDigest,candidateSigningMessage,registryCount,registryHead,expiresAt');
 if(!id(x.attemptId)||!count(x.snapshotGeneration,Number.MAX_SAFE_INTEGER)||!hash(x.snapshotDigest)||typeof x.signature!=='string'||! /^[a-f0-9]{128}$/.test(x.signature)||
  c.status!=='publication-candidate-references-only'||c.execution!=='disabled'||!id(c.streamId)||!count(c.expectedRevision,127)||c.candidateRevision!==c.expectedRevision+1||
  !hash(c.expectedCheckpointDigest)||!hash(c.candidateDigest)||!count(c.registryCount,4096)||!hash(c.registryHead)||!time(c.expiresAt)||
  typeof c.candidateSigningMessage!=='string'||c.candidateSigningMessage.length>262144)return fail();
 let decoded:unknown;try{decoded=JSON.parse(c.candidateSigningMessage);}catch{return fail();}
 if(!Array.isArray(decoded)||decoded.length!==2||decoded[0]!=='checkpoint-signing-v1'||JSON.stringify(decoded)!==c.candidateSigningMessage)return fail();
 const b=exact(decoded[1],'streamId,issuerId,revision,previousDigest,registryCount,registryHead,namespaces,issuedAt,expiresAt');
 if(b.streamId!==c.streamId||!id(b.issuerId)||b.revision!==c.candidateRevision||b.previousDigest!==c.expectedCheckpointDigest||b.registryCount!==c.registryCount||b.registryHead!==c.registryHead||
  b.expiresAt!==c.expiresAt||!time(b.issuedAt)||c.expiresAt<=b.issuedAt||c.expiresAt-b.issuedAt>30000||!Array.isArray(b.namespaces)||b.namespaces.length>128)return fail();
 // Exact Phase 22 record digest preimage, not a hash of reserialized SQL JSON.
 const canonicalRecord=JSON.stringify(['checkpoint-record-v1',c.candidateSigningMessage,x.signature]);
 if(createHash('sha256').update(canonicalRecord).digest('hex')!==c.candidateDigest)return fail();
 const request=Object.freeze({attemptId:x.attemptId,streamId:c.streamId,issuerId:b.issuerId,expectedRevision:c.expectedRevision,expectedCheckpointDigest:c.expectedCheckpointDigest,
  candidateRevision:c.candidateRevision,candidateDigest:c.candidateDigest,registryCount:c.registryCount,registryHead:c.registryHead,
  snapshotGeneration:x.snapshotGeneration,snapshotDigest:x.snapshotDigest,issuedAt:b.issuedAt,expiresAt:c.expiresAt});
 const proposalDigest=sha(['checkpoint-publication-attempt-v1',request]);
 // Synthetic exact read reference, not a receipt issuer or evidence of commit.
 const committedEvidenceDigest=sha(['checkpoint-publication-committed-reference-v1',proposalDigest,c.candidateDigest]);
 return Object.freeze({request,proposalDigest,canonicalRecord,committedEvidenceDigest,execution:'disabled' as const});
}
// A future durable adapter must compare these values under its write locks.
// This pure comparison never authorizes publication and does not acquire state.
export function reviewCheckpointPublicationBoundary(raw:unknown,rawCurrent:unknown,now:unknown){
 const p=prepareCheckpointPublicationAttempt(raw),r=p.request;
 const current=exact(rawCurrent,'streamId,revision,checkpointDigest,registryCount,registryHead,snapshotGeneration,snapshotDigest');
 if(!time(now))return fail();
 const matches=current.streamId===r.streamId&&current.revision===r.expectedRevision&&current.checkpointDigest===r.expectedCheckpointDigest&&
  current.registryCount===r.registryCount&&current.registryHead===r.registryHead&&current.snapshotGeneration===r.snapshotGeneration&&current.snapshotDigest===r.snapshotDigest&&now>=r.issuedAt&&now<r.expiresAt;
 return Object.freeze({status:matches?'snapshot-matches-only' as const:'held' as const,proposalDigest:p.proposalDigest,execution:'disabled' as const});
}
// Historical recovery does not require a still-current candidate. It requires
// an exact committed record reference. No final rejection/tombstone protocol
// exists for publication yet; absence and rejection claims remain unknown.
export function reviewCheckpointPublicationRecovery(raw:unknown,observations:readonly unknown[]){
 const p=prepareCheckpointPublicationAttempt(raw),r=reviewBoundAdmissionOutcome(p,observations);
 const committed=r.status==='committed-reference'&&r.recordId===p.request.attemptId&&r.evidenceDigest===p.committedEvidenceDigest;
 const status=r.status==='not-submitted'?'not-submitted' as const:committed?'committed-reference' as const:'unknown' as const;
 return Object.freeze({status,conflict:r.conflict,proposalDigest:p.proposalDigest,candidateDigest:p.request.candidateDigest,execution:'disabled' as const});
}
