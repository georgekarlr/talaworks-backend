// Private review contract: signature verification is not a drain authority.
import {createHash,verify} from 'node:crypto';
import {storageId} from './user-storage-repository-scope.ts';
import {parseWorkflowWriterDrainInventory,type WriterInventoryScope} from './workflow-writer-drain-inventory.ts';
import {prepareWriterCompletionTrust,type WriterCompletionTrust} from './workflow-writer-completion-trust.ts';
export type {WriterCompletionTrust} from './workflow-writer-completion-trust.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_COMPLETION_UNVERIFIED');};
const digest=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const epoch=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
const domain='talaworks-workflow-writer-completion-v1\n';
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export type WriterAdmissionContext=Readonly<{writerPrincipalId:string;writerSessionId:string;operations:readonly Readonly<{operationId:string;admittedAt:number}>[]}>;
export function reviewWorkflowWriterCompletionEvidence(rawInventory:unknown,scope:WriterInventoryScope,admission:WriterAdmissionContext,rawReceipts:unknown,trust:WriterCompletionTrust){
 const inventory=parseWorkflowWriterDrainInventory(rawInventory,scope),now=Date.now();
 const pinned=prepareWriterCompletionTrust(trust,scope,now);
 if(!admission||!storageId(admission.writerPrincipalId)||!storageId(admission.writerSessionId)||!Array.isArray(admission.operations)||admission.operations.length!==inventory.operations.length||
  !Array.isArray(rawReceipts)||rawReceipts.length>inventory.operations.length)return fail();
 const admissions=Array.from(admission.operations,(raw,i)=>{
  const a=exact(raw,'admittedAt,operationId');
  if(a.operationId!==inventory.operations[i].operationId||!epoch(a.admittedAt)||a.admittedAt>now)return fail();
  return Object.freeze({admittedAt:a.admittedAt,operationId:inventory.operations[i].operationId});
 });
 const seen=new Set<string>();
 const receipts=Array.from(rawReceipts,raw=>{
  const r=exact(raw,'payload,signature');
  if(typeof r.payload!=='string'||Buffer.byteLength(r.payload,'utf8')>2048||typeof r.signature!=='string'||!/^[A-Za-z0-9_-]{86}$/.test(r.signature))return fail();
  const sig=Buffer.from(r.signature,'base64url');
  if(sig.length!==64||sig.toString('base64url')!==r.signature)return fail();
  let value:unknown;try{value=JSON.parse(r.payload);}catch{return fail();}
  const p=exact(value,'action,admittedAt,attemptId,bindingFingerprint,bindingMode,collectorId,completedAt,destinationId,intentDigest,jobId,objectId,operationId,organizationId,providerEvidenceDigest,recordedAt,reservationId,sequence,terminalOutcome,transferKind,version,writerPrincipalId,writerSessionId');
  // Canonical flat JSON prevents duplicate-key and alternate encoding ambiguity.
  if(JSON.stringify(Object.fromEntries(Object.keys(p).sort().map(k=>[k,p[k]])))!==r.payload)return fail();
  const pin=pinned.resolve(p.collectorId,p.recordedAt);
  if(!verify(null,Buffer.from(domain+r.payload,'utf8'),pin.key,sig))return fail();
  if(!storageId(p.operationId)||seen.has(p.operationId))return fail();
  const op=inventory.operations.find(o=>o.operationId===p.operationId),a=admissions.find(o=>o.operationId===p.operationId);
  if(!op||!a||p.version!==1||!storageId(p.collectorId)||p.jobId!==inventory.jobId||p.attemptId!==inventory.attemptId||p.organizationId!==inventory.organizationId||
   p.reservationId!==inventory.reservationId||p.objectId!==inventory.objectId||p.destinationId!==inventory.destinationId||p.bindingMode!==inventory.bindingMode||p.bindingFingerprint!==inventory.bindingFingerprint||p.transferKind!==inventory.transferKind||
   p.writerPrincipalId!==admission.writerPrincipalId||p.writerSessionId!==admission.writerSessionId||p.admittedAt!==a.admittedAt||p.sequence!==op.sequence||p.action!==op.action||p.intentDigest!==op.intentDigest||
   p.terminalOutcome!=='provider-terminal-confirmed'||!digest(p.providerEvidenceDigest)||!epoch(p.completedAt)||!epoch(p.recordedAt)||p.completedAt<a.admittedAt||p.recordedAt<p.completedAt||p.recordedAt>now)return fail();
  seen.add(p.operationId);
  return Object.freeze({operationId:op.operationId,sequence:op.sequence,intentDigest:op.intentDigest,collectorId:p.collectorId,payload:r.payload,signature:r.signature,
   receiptDigest:createHash('sha256').update(domain+r.payload+'\n'+r.signature,'utf8').digest('hex'),eligibleForNewReceipt:pin.eligibleForNewReceipt});
 }).sort((a,b)=>a.sequence-b.sequence);
 // Authenticated evidence coverage is not physical drain, a fence, or cleanup approval.
 return Object.freeze({trustRevision:pinned.revision,trustDigest:pinned.digest,receipts:Object.freeze(receipts),unresolvedOperationIds:Object.freeze(inventory.operations.filter(o=>!seen.has(o.operationId)).map(o=>o.operationId)),physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
}
