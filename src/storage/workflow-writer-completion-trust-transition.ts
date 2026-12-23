// Private history transition review. A checkpoint must come from an independently
// authenticated durable store. This function neither creates nor saves one.
import {prepareWriterCompletionTrust,type WriterCompletionTrust} from './workflow-writer-completion-trust.ts';
import type {WriterInventoryScope} from './workflow-writer-drain-inventory.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_TRUST_HISTORY_UNVERIFIED');};
const epoch=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
export type WriterCollectorCheckpoint=Readonly<{revision:number;digest:string;acceptedAt:number}>;
export function reviewWriterCollectorTransition(scope:WriterInventoryScope,previous:WriterCompletionTrust,next:WriterCompletionTrust,checkpoint:WriterCollectorCheckpoint,now=Date.now()){
 if(!checkpoint||Object.keys(checkpoint).sort().join(',')!=='acceptedAt,digest,revision'||!epoch(now)||!epoch(checkpoint.acceptedAt)||checkpoint.acceptedAt>now||
  !epoch(checkpoint.revision)||typeof checkpoint.digest!=='string'||!(/^[a-f0-9]{64}$/.test(checkpoint.digest)))return fail();
 const before=prepareWriterCompletionTrust(previous,scope,checkpoint.acceptedAt),after=prepareWriterCompletionTrust(next,scope,now);
 if(before.revision!==checkpoint.revision||before.digest!==checkpoint.digest)return fail();
 // Same-revision reread is valid only for identical canonical content.
 if(after.revision===before.revision){
  if(after.digest!==before.digest)return fail();
  return Object.freeze({status:'review-only' as const,change:'unchanged' as const,proposedCheckpoint:Object.freeze({...checkpoint}),physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
 }
 if(after.revision!==before.revision+1||now<=checkpoint.acceptedAt)return fail();
 const prior=new Map(before.snapshot.keys.map(k=>[k.collectorId,k]));
 const future=new Map(after.snapshot.keys.map(k=>[k.collectorId,k]));
 const priorBytes=new Set(before.snapshot.keys.map(k=>k.publicKeyHex));
 // Keep tombstones forever within this bounded v1 registry. No removal,
 // replacement or relabeling, including compromised keys. No window extension.
 for(const old of before.snapshot.keys){
  const k=future.get(old.collectorId);
  if(!k||k.publicKeyHex!==old.publicKeyHex||k.notBefore!==old.notBefore||k.notAfter>old.notAfter)return fail();
  if(old.state==='revoked'&&(k.state!=='revoked'||k.notAfter!==old.notAfter))return fail();
  if(old.state==='retired'&&(k.state==='active'||k.notAfter!==old.notAfter))return fail();
  if(old.state==='active'&&k.state!=='retired'&&k.notAfter!==old.notAfter)return fail();
  if(old.state==='active'&&k.state==='retired'&&k.notAfter<Math.min(old.notAfter,checkpoint.acceptedAt))return fail();
 }
 for(const k of after.snapshot.keys){
  if(prior.has(k.collectorId))continue;
  if(priorBytes.has(k.publicKeyHex)||k.state!=='active'||k.notBefore<checkpoint.acceptedAt||k.notAfter<=now)return fail();
 }
 return Object.freeze({status:'review-only' as const,change:'next-revision' as const,
  proposedCheckpoint:Object.freeze({revision:after.revision,digest:after.digest,acceptedAt:now}),physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
}
