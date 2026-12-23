import {test} from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {planWorkflowWriterCompletionIngestion,reviewWorkflowWriterCompletionCapacity} from '../src/storage/workflow-writer-completion-ingestion-plan.ts';
import type {WriterInventoryScope} from '../src/storage/workflow-writer-drain-inventory.ts';
import {reviewWriterReserveAllocation,reviewWriterReserveConsumption,type WriterReserveReviewSnapshot} from '../src/storage/workflow-writer-completion-reserve-review.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const hash=(n:number)=>n.toString(16).padStart(64,'0');
const scope:WriterInventoryScope={jobId:id(1),attemptId:id(2),organizationId:id(3),reservationId:id(4),objectId:id(5),destinationId:id(6),bindingMode:'talaworks_managed',bindingFingerprint:hash(1),transferKind:'multipart',lastOperationId:id(8),lastIntentDigest:hash(8)};
const ops=[{operationId:id(7),intentDigest:hash(7),sequence:1,action:'start',ledgerAcknowledged:true},{operationId:id(8),intentDigest:hash(8),sequence:2,action:'part',ledgerAcknowledged:false}];
const {lastOperationId,lastIntentDigest,...identity}=scope;
const inventory={...identity,operations:ops,physicalDrain:'unverified',externalWriters:'unverified'};
const denied=/WORKFLOW_WRITER_(INGESTION|COMPLETION|INVENTORY)_UNVERIFIED/;
function fixture(){
 const now=Date.now(),{privateKey,publicKey}=generateKeyPairSync('ed25519');
 const collectorId=id(20);
 const trust={requiredRevision:1,registry:{revision:1,organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint,keys:[{collectorId,publicKeyDer:publicKey.export({type:'spki',format:'der'}),notBefore:now-30000,notAfter:now+60000,state:'active' as const}]}};
 const admission={writerPrincipalId:id(21),writerSessionId:id(22),operations:ops.map((o,i)=>({operationId:o.operationId,admittedAt:now-10000+i*1000}))};
 function receipt(i:number,changes:Record<string,unknown>={}){
  const {ledgerAcknowledged,...op}=ops[i];const p={...identity,...op,version:1,collectorId,writerPrincipalId:admission.writerPrincipalId,writerSessionId:admission.writerSessionId,admittedAt:admission.operations[i].admittedAt,completedAt:now-1000,recordedAt:now-500,terminalOutcome:'provider-terminal-confirmed',providerEvidenceDigest:hash(30+i),...changes};
  const payload=JSON.stringify(Object.fromEntries(Object.entries(p).sort(([a],[b])=>a<b?-1:a>b?1:0)));
  return {payload,signature:sign(null,Buffer.from('talaworks-workflow-writer-completion-v1\n'+payload),privateKey).toString('base64url')};
 }
 const plan=(stored:unknown,incoming:unknown)=>planWorkflowWriterCompletionIngestion(inventory,scope,admission,stored,incoming,trust);
 return {receipt,plan};
}
function quote(p:ReturnType<typeof planWorkflowWriterCompletionIngestion>,bytes=1000){return {jobId:p.jobId,attemptId:p.attemptId,organizationId:p.organizationId,storedAt:'2026-12-12T10:00:00.123456+00:00',items:p.candidates.map(r=>({operationId:r.operation_id,receiptDigest:r.receipt_digest,rowBytes:bytes}))};}
test('new valid receipt creates only immutable review candidate, retains missing operation',()=>{const f=fixture(),p=f.plan([],[f.receipt(0)]);assert.equal(p.candidates.length,1);assert.equal(p.candidates[0].operation_id,id(7));assert.deepEqual(p.unresolvedOperationIds,[id(8)]);assert.equal(p.status,'review-only');assert.ok(Object.isFrozen(p)&&Object.isFrozen(p.candidates)&&Object.isFrozen(p.candidates[0]));});
test('exact persisted replay has zero new candidates and zero proposed cost',()=>{const f=fixture(),r=f.receipt(0),stored=f.plan([],[r]).candidates,p=f.plan(stored,[r]);assert.equal(p.candidates.length,0);assert.deepEqual(p.replayedOperationIds,[id(7)]);assert.equal(reviewWorkflowWriterCompletionCapacity(p,quote(p),0n).proposedChargeBytes,0n);});
test('new and replayed receipts have separate accounting and complete coverage remains non-authorizing',()=>{const f=fixture(),a=f.receipt(0),b=f.receipt(1),p=f.plan(f.plan([],[a]).candidates,[b,a]);assert.deepEqual(p.candidates.map(x=>x.operation_id),[id(8)]);assert.deepEqual(p.replayedOperationIds,[id(7)]);assert.deepEqual(p.unresolvedOperationIds,[]);assert.equal(p.physicalDrain,'unverified');assert.equal(p.externalWriters,'unverified');assert.equal(reviewWorkflowWriterCompletionCapacity(p,quote(p),1000n).proposedRemainingBytes,0n);});
test('different valid evidence for an existing operation is a conflict, not an update',()=>{const f=fixture(),stored=f.plan([],[f.receipt(0)]).candidates;assert.throws(()=>f.plan(stored,[f.receipt(0,{providerEvidenceDigest:hash(99)})]),denied);});
test('stored metadata and original signed envelope must both verify',()=>{const f=fixture(),row=f.plan([],[f.receipt(0)]).candidates[0];for(const patch of [{org_id:id(99)},{job_id:id(99)},{destination_id:id(99)},{attempt_id:id(99)},{operation_id:id(99)},{collector_id:id(99)},{sequence:2},{intent_digest:hash(99)},{receipt_digest:hash(99)},{payload:row.payload+' '},{signature:row.signature+'='},{extra:true}])assert.throws(()=>f.plan([{...row,...patch}],[]),denied);});
test('duplicate stored or incoming rows and sparse stored arrays fail closed',()=>{const f=fixture(),r=f.receipt(0),row=f.plan([],[r]).candidates[0],sparse=[row,row];delete sparse[0];for(const rows of [[row,row],sparse])assert.throws(()=>f.plan(rows,[]),denied);assert.throws(()=>f.plan([],[r,r]),denied);});
test('invalid incoming evidence prevents a mixed batch plan',()=>{const f=fixture();assert.throws(()=>f.plan([],[f.receipt(0),f.receipt(1,{terminalOutcome:'unknown'})]),denied);});
test('capacity charges new rows only and rejects insufficient hypothetical capacity without decrement',()=>{const f=fixture(),p=f.plan([],[f.receipt(1),f.receipt(0)]),q=quote(p,1234);const x=reviewWorkflowWriterCompletionCapacity(p,q,2467n);assert.equal(x.proposedChargeBytes,2468n);assert.equal(x.capacity,'insufficient');assert.equal(x.proposedRemainingBytes,null);const y=reviewWorkflowWriterCompletionCapacity(p,q,2468n);assert.equal(y.capacity,'fits-hypothetical-budget');assert.equal(y.proposedRemainingBytes,0n);assert.equal(y.physicalDrain,'unverified');});
test('quote must bind exact scope and ordered new receipt identities',()=>{const f=fixture(),p=f.plan([],[f.receipt(0),f.receipt(1)]),q=quote(p);for(const patch of [{jobId:id(99)},{attemptId:id(99)},{organizationId:id(99)},{storedAt:'invalid'},{items:[]},{items:[q.items[1],q.items[0]]},{items:[{...q.items[0],receiptDigest:hash(99)},q.items[1]]},{items:[{...q.items[0],operationId:id(99)},q.items[1]]},{extra:true}])assert.throws(()=>reviewWorkflowWriterCompletionCapacity(p,{...q,...patch},10000n),denied);});
test('capacity requires safe positive row byte integers and nonnegative bigint budget',()=>{const f=fixture(),p=f.plan([],[f.receipt(0)]),q=quote(p);for(const bytes of [0,-1,1.5,Infinity,Number.MAX_SAFE_INTEGER+1,'1000'])assert.throws(()=>reviewWorkflowWriterCompletionCapacity(p,{...q,items:[{...q.items[0],rowBytes:bytes}]},10000n),denied);assert.throws(()=>reviewWorkflowWriterCompletionCapacity(p,q,-1n),denied);});
test('sum uses exact bigint arithmetic even above safe numeric range',()=>{const f=fixture(),p=f.plan([],[f.receipt(0),f.receipt(1)]),q=quote(p,Number.MAX_SAFE_INTEGER);const total=2n*BigInt(Number.MAX_SAFE_INTEGER);assert.equal(reviewWorkflowWriterCompletionCapacity(p,q,total).proposedChargeBytes,total);});
test('signed planner and dedicated reserve review compose without replay charge or surplus release',()=>{
 const f=fixture(),a=f.receipt(0),b=f.receipt(1),p=f.plan([],[a]);
 const s:WriterReserveReviewSnapshot={attemptId:p.attemptId,organizationId:p.organizationId,transferKind:p.transferKind,usedBytes:1000n,reservedBytes:2000n,limitBytes:100000n,legacyReservedBytes:2000n,otherEvidenceReservedBytes:0n,hold:null,storedRows:0,storedBytes:0n};
 const allocation=reviewWriterReserveAllocation(s);assert.equal(allocation.capacity,'fits-review-budget');
 const held={...s,reservedBytes:allocation.proposedReservedBytes!,hold:{initialBytes:allocation.proposedInitialBytes,remainingBytes:allocation.proposedInitialBytes}};
 const first=reviewWriterReserveConsumption(p,quote(p,1200),held);
 const next={...held,usedBytes:first.proposedUsedBytes,reservedBytes:first.proposedReservedBytes,storedRows:first.proposedStoredRows,storedBytes:first.proposedStoredBytes,hold:{...held.hold,remainingBytes:first.proposedRemainingBytes}};
 const mixed=f.plan(p.candidates,[a,b]),second=reviewWriterReserveConsumption(mixed,quote(mixed,1400),next);
 assert.deepEqual(mixed.replayedOperationIds,[id(7)]);assert.deepEqual(mixed.unresolvedOperationIds,[]);assert.equal(second.proposedChargeBytes,1400n);assert.equal(second.proposedStoredBytes,2600n);
 assert.equal(second.proposedUsedBytes,3600n);assert.equal(second.proposedRemainingBytes,allocation.proposedInitialBytes-2600n);assert.equal(second.proposedUsedBytes+second.proposedReservedBytes,held.usedBytes+held.reservedBytes);assert.equal(second.physicalDrain,'unverified');
});
