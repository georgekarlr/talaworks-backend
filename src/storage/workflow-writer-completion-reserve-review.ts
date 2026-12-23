// Review-only accounting model; no allocator, database mutation or settlement.
import {storageId} from './user-storage-repository-scope.ts';
import {reviewWorkflowWriterCompletionCapacity,type WriterCompletionIngestionPlan} from './workflow-writer-completion-ingestion-plan.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_RESERVE_UNVERIFIED');};
const max=9007199254740991n;
// Provisional conservative ceiling for the envelope row only, not measured
// database bytes or a budget approval. Supporting evidence needs its own review.
export const WRITER_COMPLETION_ROW_CEILING=16384n;
type Kind='single'|'multipart';
const count=(kind:Kind)=>kind==='single'?1:kind==='multipart'?4:fail();
const bytes=(x:unknown):x is bigint=>typeof x==='bigint'&&x>=0n&&x<=max;
export type WriterReserveReviewSnapshot=Readonly<{
 attemptId:string;organizationId:string;transferKind:Kind;
 usedBytes:bigint;reservedBytes:bigint;limitBytes:bigint|null;
 legacyReservedBytes:bigint;otherEvidenceReservedBytes:bigint;
 hold:Readonly<{initialBytes:bigint;remainingBytes:bigint}>|null;
 storedRows:number;storedBytes:bigint;
}>;
function checked(s:WriterReserveReviewSnapshot){
 if(!s||!storageId(s.attemptId)||!storageId(s.organizationId))return fail();
 const slots=count(s.transferKind),initial=BigInt(slots)*WRITER_COMPLETION_ROW_CEILING;
 if(!bytes(s.usedBytes)||!bytes(s.reservedBytes)||s.usedBytes+s.reservedBytes>max||
  !(s.limitBytes===null||bytes(s.limitBytes))||!bytes(s.legacyReservedBytes)||!bytes(s.otherEvidenceReservedBytes)||
  !bytes(s.storedBytes)||s.storedBytes>s.usedBytes||!Number.isSafeInteger(s.storedRows)||s.storedRows<0||s.storedRows>slots)return fail();
 if(s.hold===null){if(s.storedRows!==0||s.storedBytes!==0n)return fail();}
 else if(!s.hold||s.hold.initialBytes!==initial||!bytes(s.hold.remainingBytes)||s.hold.remainingBytes>initial||
  initial-s.hold.remainingBytes!==s.storedBytes||s.storedBytes>BigInt(s.storedRows)*WRITER_COMPLETION_ROW_CEILING||
  s.storedBytes<BigInt(s.storedRows)||s.storedRows===0&&s.storedBytes!==0n||
  s.hold.remainingBytes<BigInt(slots-s.storedRows)*WRITER_COMPLETION_ROW_CEILING)return fail();
 if(s.reservedBytes!==s.legacyReservedBytes+s.otherEvidenceReservedBytes+(s.hold?.remainingBytes??0n))return fail();
 return {slots,initial};
}
// Private SQL projection uses decimal strings for exact byte quantities.
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
function decimal(x:unknown){
 if(typeof x!=='string'||!/^(0|[1-9][0-9]{0,15})$/.test(x))return fail();
 const n=BigInt(x);if(!bytes(n))return fail();return n;
}
export function parseWriterReserveReviewSnapshot(raw:unknown,expected:Readonly<Pick<WriterReserveReviewSnapshot,'attemptId'|'organizationId'|'transferKind'>>){
 const p=exact(raw,'attemptId,hold,legacyReservedBytes,limitBytes,organizationId,otherEvidenceReservedBytes,reservedBytes,storedBytes,storedRows,transferKind,usedBytes');
 if(!expected||p.attemptId!==expected.attemptId||p.organizationId!==expected.organizationId||p.transferKind!==expected.transferKind||typeof p.storedRows!=='number')return fail();
 const h=p.hold===null?null:exact(p.hold,'initialBytes,remainingBytes');
 const s=Object.freeze({attemptId:expected.attemptId,organizationId:expected.organizationId,transferKind:expected.transferKind,
  usedBytes:decimal(p.usedBytes),reservedBytes:decimal(p.reservedBytes),limitBytes:p.limitBytes===null?null:decimal(p.limitBytes),
  legacyReservedBytes:decimal(p.legacyReservedBytes),otherEvidenceReservedBytes:decimal(p.otherEvidenceReservedBytes),
  hold:h===null?null:Object.freeze({initialBytes:decimal(h.initialBytes),remainingBytes:decimal(h.remainingBytes)}),storedRows:p.storedRows,storedBytes:decimal(p.storedBytes)});
 checked(s);return s;
}
export function reviewWriterReserveAllocation(s:WriterReserveReviewSnapshot){
 const {initial}=checked(s);
 if(s.hold!==null)return fail();
 const total=s.usedBytes+s.reservedBytes+initial;
 const capacity=s.limitBytes===null?'limit-unconfigured':total>max||total>s.limitBytes?'insufficient':'fits-review-budget';
 return Object.freeze({status:'review-only' as const,proposedInitialBytes:initial,capacity,
  proposedUsedBytes:s.usedBytes,proposedReservedBytes:capacity==='fits-review-budget'?s.reservedBytes+initial:null,
  physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
}
// Future callers must obtain all inputs within one canonical locked transaction.
// No returned value is a permission to persist or a committed quota change.
export function reviewWriterReserveConsumption(plan:WriterCompletionIngestionPlan,quote:unknown,s:WriterReserveReviewSnapshot){
 const {slots}=checked(s);
 if(!s.hold||plan.attemptId!==s.attemptId||plan.organizationId!==s.organizationId||plan.transferKind!==s.transferKind||
  plan.existingReceiptCount!==s.storedRows||!Number.isSafeInteger(plan.admittedOperationCount)||plan.admittedOperationCount<1||plan.admittedOperationCount>slots||
  s.storedRows+plan.candidates.length+plan.unresolvedOperationIds.length!==plan.admittedOperationCount)return fail();
 const q=reviewWorkflowWriterCompletionCapacity(plan,quote,s.hold.remainingBytes);
 // Capacity parser has checked the exact shape, identity and numeric types.
 const items=(quote as {items:readonly {rowBytes:number}[]}).items;
 if(items.some(x=>BigInt(x.rowBytes)>WRITER_COMPLETION_ROW_CEILING)||q.proposedRemainingBytes===null)return fail();
 const rows=s.storedRows+plan.candidates.length,charge=q.proposedChargeBytes;
 const remaining=q.proposedRemainingBytes,used=s.usedBytes+charge,reserved=s.reservedBytes-charge;
 if(!bytes(used)||!bytes(reserved)||remaining<BigInt(slots-rows)*WRITER_COMPLETION_ROW_CEILING||used+reserved!==s.usedBytes+s.reservedBytes)return fail();
 return Object.freeze({status:'review-only' as const,proposedChargeBytes:charge,proposedUsedBytes:used,proposedReservedBytes:reserved,
  proposedRemainingBytes:remaining,proposedStoredRows:rows,proposedStoredBytes:s.storedBytes+charge,
  physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
}
