// Pure review planner. Never persists evidence, spends quota, or authorizes cleanup.
import {reviewWorkflowWriterCompletionEvidence,type WriterAdmissionContext,type WriterCompletionTrust} from './workflow-writer-completion-evidence.ts';
import type {WriterInventoryScope} from './workflow-writer-drain-inventory.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_INGESTION_UNVERIFIED');};
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
type Receipt=ReturnType<typeof reviewWorkflowWriterCompletionEvidence>['receipts'][number];
function candidate(s:WriterInventoryScope,r:Receipt){
 return Object.freeze({operation_id:r.operationId,job_id:s.jobId,attempt_id:s.attemptId,org_id:s.organizationId,destination_id:s.destinationId,
  sequence:r.sequence,intent_digest:r.intentDigest,collector_id:r.collectorId,receipt_digest:r.receiptDigest,payload:r.payload,signature:r.signature});
}
const rowKeys='attempt_id,collector_id,destination_id,intent_digest,job_id,operation_id,org_id,payload,receipt_digest,sequence,signature';
// Stored rows are a trusted canonical DB projection excluding stored_at.
// Reverify their original signed bytes; do not trust cached receipt digests.
export function planWorkflowWriterCompletionIngestion(rawInventory:unknown,scope:WriterInventoryScope,admission:WriterAdmissionContext,rawStored:unknown,rawIncoming:unknown,trust:WriterCompletionTrust){
 const s=Object.freeze({...scope});
 if(!Array.isArray(rawStored)||rawStored.length>4)return fail();
 const stored=Array.from(rawStored,x=>exact(x,rowKeys));
 let stamp:Readonly<{revision:number;digest:string}>|undefined;
 const review=(receipts:unknown)=>{
  const result=reviewWorkflowWriterCompletionEvidence(rawInventory,s,admission,receipts,trust);
  if(stamp&&(stamp.revision!==result.trustRevision||stamp.digest!==result.trustDigest))return fail();
  stamp=Object.freeze({revision:result.trustRevision,digest:result.trustDigest});return result;
 };
 const existing=review(stored.map(x=>({payload:x.payload,signature:x.signature}))).receipts;
 const current=new Map<string,ReturnType<typeof candidate>>();
 for(const receipt of existing){
  const row=candidate(s,receipt),original=stored.find(x=>x.operation_id===row.operation_id);
  if(!original||Object.keys(row).some(k=>original[k]!==row[k as keyof typeof row]))return fail();
  current.set(row.operation_id,row);
 }
 const incoming=review(rawIncoming).receipts;
 const candidates:ReturnType<typeof candidate>[]=[];const replayedOperationIds:string[]=[];
 for(const receipt of incoming){
  const row=candidate(s,receipt),prior=current.get(row.operation_id);
  if(prior){
   if(Object.keys(row).some(k=>prior[k as keyof typeof row]!==row[k as keyof typeof row]))return fail();
   replayedOperationIds.push(row.operation_id);
  }else{
   // Historical keys may authenticate exact stored history, never new rows.
   if(!receipt.eligibleForNewReceipt)return fail();
   candidates.push(row);current.set(row.operation_id,row);
  }
 }
 // Recheck the union to bind coverage to all canonical admissions, not just the new batch.
 const combined=review([...current.values()].map(x=>({payload:x.payload,signature:x.signature})));
 if(candidates.some(row=>!combined.receipts.find(r=>r.operationId===row.operation_id)?.eligibleForNewReceipt))return fail();
 return Object.freeze({status:'review-only' as const,jobId:s.jobId,attemptId:s.attemptId,organizationId:s.organizationId,transferKind:s.transferKind,
  trustRevision:combined.trustRevision,trustDigest:combined.trustDigest,existingReceiptCount:existing.length,admittedOperationCount:combined.receipts.length+combined.unresolvedOperationIds.length,
  candidates:Object.freeze(candidates),replayedOperationIds:Object.freeze(replayedOperationIds),unresolvedOperationIds:combined.unresolvedOperationIds,
  physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
}
export type WriterCompletionIngestionPlan=ReturnType<typeof planWorkflowWriterCompletionIngestion>;
// The quote must come from the private database row-byte projection. The
// proposed dedicated capacity is an independent hypothetical review input,
// NOT the existing transfer reserve or an approved allocation.
export function reviewWorkflowWriterCompletionCapacity(plan:WriterCompletionIngestionPlan,rawQuote:unknown,dedicatedAvailableBytes:bigint){
 const q=exact(rawQuote,'attemptId,items,jobId,organizationId,storedAt');
 if(plan.status!=='review-only'||q.jobId!==plan.jobId||q.attemptId!==plan.attemptId||q.organizationId!==plan.organizationId||
  typeof q.storedAt!=='string'||!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?\+00:00$/.test(q.storedAt)||!Number.isFinite(Date.parse(q.storedAt))||
  !Array.isArray(q.items)||q.items.length!==plan.candidates.length||typeof dedicatedAvailableBytes!=='bigint'||dedicatedAvailableBytes<0n)return fail();
 let bytes=0n;
 for(let i=0;i<q.items.length;i++){
  const x=exact(q.items[i],'operationId,receiptDigest,rowBytes'),row=plan.candidates[i];
  if(x.operationId!==row.operation_id||x.receiptDigest!==row.receipt_digest||typeof x.rowBytes!=='number'||!Number.isSafeInteger(x.rowBytes)||x.rowBytes<1)return fail();
  bytes+=BigInt(x.rowBytes);
 }
 const fits=bytes<=dedicatedAvailableBytes;
 return Object.freeze({status:'review-only' as const,storedAt:q.storedAt,proposedChargeBytes:bytes,proposedRemainingBytes:fits?dedicatedAvailableBytes-bytes:null,
  capacity:fits?'fits-hypothetical-budget' as const:'insufficient' as const,physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
}
