// Pure restoration and append review. No head store, signer, transaction or write authority.
import {verifyWriterCollectorCheckpoint,type WriterCheckpointHead,type WriterCheckpointRoot} from './workflow-writer-collector-checkpoint.ts';
import {reviewWriterCollectorTransition} from './workflow-writer-completion-trust-transition.ts';
import type {WriterCompletionTrust,WriterCompletionCollectorKey} from './workflow-writer-completion-trust.ts';
import type {WriterInventoryScope} from './workflow-writer-drain-inventory.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_CHECKPOINT_ACCEPTANCE_UNVERIFIED');};
const epoch=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
const digest=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
// Bound full-chain restore work; exhaustion requires a reviewed history design,
// not history truncation or resetting the approved genesis.
export const WRITER_CHECKPOINT_HISTORY_LIMIT=128;
function exact(raw:unknown,keys:readonly string[]){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const found=Object.keys(raw).sort();
 if(found.length!==keys.length||found.some((k,i)=>k!==keys[i]))return fail();
 return raw as Record<string,unknown>;
}
function head(raw:unknown):WriterCheckpointHead{
 const h=exact(raw,['acceptedAt','digest','previousDigest','revision']);
 if(!epoch(h.revision)||!epoch(h.acceptedAt)||!digest(h.digest)||
  (h.revision===1?h.previousDigest!==null:!digest(h.previousDigest)||h.previousDigest===h.digest))return fail();
 return Object.freeze({revision:h.revision,digest:h.digest,acceptedAt:h.acceptedAt,previousDigest:h.previousDigest as string|null});
}
const sameHead=(a:WriterCheckpointHead,b:WriterCheckpointHead)=>a.revision===b.revision&&a.digest===b.digest&&a.acceptedAt===b.acceptedAt&&a.previousDigest===b.previousDigest;
// Private persisted projection: the exact signed bytes and canonical snapshot,
// with safe epoch/revision integers. No caller-supplied parsed registry trusted.
function decode(raw:unknown,scope:WriterInventoryScope,root:WriterCheckpointRoot,now:number){
 const row=exact(raw,['acceptedAt','canonicalSnapshot','digest','payload','previousDigest','revision','signature']);
 const h=head({revision:row.revision,digest:row.digest,acceptedAt:row.acceptedAt,previousDigest:row.previousDigest});
 if(typeof row.canonicalSnapshot!=='string'||Buffer.byteLength(row.canonicalSnapshot,'utf8')>8192||typeof row.payload!=='string'||typeof row.signature!=='string')return fail();
 const s=exact(JSON.parse(row.canonicalSnapshot),['bindingFingerprint','bindingMode','destinationId','keys','organizationId','revision']);
 if(s.revision!==h.revision||s.organizationId!==scope.organizationId||s.destinationId!==scope.destinationId||s.bindingMode!==scope.bindingMode||s.bindingFingerprint!==scope.bindingFingerprint||!Array.isArray(s.keys)||s.keys.length<1||s.keys.length>16)return fail();
 const keys:WriterCompletionCollectorKey[]=Array.from(s.keys,rawKey=>{
  const k=exact(rawKey,['collectorId','notAfter','notBefore','publicKeyHex','state']);
  if(typeof k.collectorId!=='string'||typeof k.publicKeyHex!=='string'||!(/^[a-f0-9]{88}$/.test(k.publicKeyHex))||!epoch(k.notBefore)||!epoch(k.notAfter)||(k.state!=='active'&&k.state!=='retired'&&k.state!=='revoked'))return fail();
  return {collectorId:k.collectorId,publicKeyDer:Buffer.from(k.publicKeyHex,'hex'),notBefore:k.notBefore,notAfter:k.notAfter,state:k.state};
 });
 const trust:WriterCompletionTrust={requiredRevision:h.revision,registry:{revision:h.revision,organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint,keys}};
 const anchor=verifyWriterCollectorCheckpoint(scope,trust,{payload:row.payload,signature:row.signature},h,root,now);
 if(anchor.canonicalSnapshot!==row.canonicalSnapshot)return fail();
 return {anchor,trust};
}
type Decoded=ReturnType<typeof decode>;
function next(previous:Decoded,candidate:Decoded,scope:WriterInventoryScope){
 const a=previous.anchor.head,b=candidate.anchor.head;
 if(b.revision!==a.revision+1||b.previousDigest!==a.digest||b.acceptedAt<=a.acceptedAt)return fail();
 const reviewed=reviewWriterCollectorTransition(scope,previous.trust,candidate.trust,{revision:a.revision,digest:a.digest,acceptedAt:a.acceptedAt},b.acceptedAt);
 if(reviewed.change!=='next-revision'||reviewed.proposedCheckpoint.digest!==b.digest||reviewed.proposedCheckpoint.revision!==b.revision||reviewed.proposedCheckpoint.acceptedAt!==b.acceptedAt)return fail();
}
export type WriterCheckpointAcceptanceContext=Readonly<{
 scope:WriterInventoryScope;root:WriterCheckpointRoot;
 // Both pins come from independently authenticated governance, not local history.
 approvedGenesis:WriterCheckpointHead;expectedHead:WriterCheckpointHead;
}>;
function history(context:WriterCheckpointAcceptanceContext,rawRows:unknown,now:number){
 if(!context||!epoch(now)||!context.root||!(context.root.publicKeyDer instanceof Uint8Array)||context.root.publicKeyDer.byteLength!==44)return fail();
 const scope=Object.freeze({...context.scope}),root=Object.freeze({rootId:context.root.rootId,publicKeyDer:Buffer.from(context.root.publicKeyDer)});
 const genesis=head(context.approvedGenesis),expected=head(context.expectedHead);
 if(genesis.revision!==1||genesis.acceptedAt>expected.acceptedAt||expected.acceptedAt>now||!Array.isArray(rawRows)||rawRows.length<1||rawRows.length>WRITER_CHECKPOINT_HISTORY_LIMIT||rawRows.length!==expected.revision)return fail();
 let current=decode(rawRows[0],scope,root,now);
 if(!sameHead(current.anchor.head,genesis))return fail();
 for(let i=1;i<rawRows.length;i++){
  const candidate=decode(rawRows[i],scope,root,now);next(current,candidate,scope);current=candidate;
 }
 if(!sameHead(current.anchor.head,expected))return fail();
 return {scope,root,current,genesis,expected};
}
export function reviewWriterCheckpointHistory(context:WriterCheckpointAcceptanceContext,rawRows:unknown,now=Date.now()){
 try{
  const h=history(context,rawRows,now);
  return Object.freeze({status:'review-only' as const,head:h.expected,genesis:h.genesis,verifiedRevisionCount:h.expected.revision,physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
 }catch{return fail();}
}
export function reviewWriterCheckpointAcceptance(context:WriterCheckpointAcceptanceContext,rawRows:unknown,rawProposed:unknown,now=Date.now()){
 try{
  const h=history(context,rawRows,now),candidate=decode(rawProposed,h.scope,h.root,now),a=h.current.anchor,b=candidate.anchor;
  // Exact replay of the current committed checkpoint only. Historical retry,
  // competing revision and altered bytes are not accepted as a new head.
  const replay=sameHead(a.head,b.head)&&a.payload===b.payload&&a.signature===b.signature&&a.canonicalSnapshot===b.canonicalSnapshot;
  if(!replay){if(h.expected.revision>=WRITER_CHECKPOINT_HISTORY_LIMIT)return fail();next(h.current,candidate,h.scope);}
  const row=replay?null:Object.freeze({org_id:h.scope.organizationId,destination_id:h.scope.destinationId,binding_mode:h.scope.bindingMode,binding_fingerprint:h.scope.bindingFingerprint,
   revision:b.head.revision,registry_digest:b.head.digest,previous_digest:b.head.previousDigest,accepted_at_ms:b.head.acceptedAt,root_id:b.rootId,canonical_snapshot:b.canonicalSnapshot,payload:b.payload,signature:b.signature});
  // This expected-head comparison is a proposed CAS condition, not an executed CAS.
  return Object.freeze({status:'review-only' as const,change:replay?'exact-replay' as const:'proposed-append' as const,expectedHead:h.expected,proposedHead:b.head,candidate:row,physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
 }catch{return fail();}
}
