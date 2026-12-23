import {test} from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {reviewWorkflowWriterCompletionEvidence,type WriterAdmissionContext} from '../src/storage/workflow-writer-completion-evidence.ts';
import type {WriterInventoryScope} from '../src/storage/workflow-writer-drain-inventory.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const hash=(n:number)=>n.toString(16).padStart(64,'0');
const scope:WriterInventoryScope={jobId:id(1),attemptId:id(2),organizationId:id(3),reservationId:id(4),objectId:id(5),destinationId:id(6),bindingMode:'talaworks_managed',bindingFingerprint:hash(1),transferKind:'multipart',lastOperationId:id(10),lastIntentDigest:hash(10)};
const ops=[{operationId:id(7),intentDigest:hash(7),sequence:1,action:'start',ledgerAcknowledged:true},{operationId:id(8),intentDigest:hash(8),sequence:2,action:'part',ledgerAcknowledged:true},{operationId:id(9),intentDigest:hash(9),sequence:3,action:'part',ledgerAcknowledged:true},{operationId:id(10),intentDigest:hash(10),sequence:4,action:'finish',ledgerAcknowledged:false}];
const {lastOperationId,lastIntentDigest,...identity}=scope;
const inventory={...identity,operations:ops,physicalDrain:'unverified',externalWriters:'unverified'};
const denied=/WORKFLOW_WRITER_COMPLETION_UNVERIFIED/;
function fixture(){
 const now=Date.now(),{privateKey,publicKey}=generateKeyPairSync('ed25519');
 const collectorId=id(20);
 const trust={requiredRevision:1,registry:{revision:1,organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint,keys:[{collectorId,publicKeyDer:publicKey.export({type:'spki',format:'der'}),notBefore:now-30000,notAfter:now+60000,state:'active' as const}]}};
 const admission:WriterAdmissionContext={writerPrincipalId:id(21),writerSessionId:id(22),operations:ops.map((o,i)=>({operationId:o.operationId,admittedAt:now-10000+i*1000}))};
 function signed(payload:string){return {payload,signature:sign(null,Buffer.from('talaworks-workflow-writer-completion-v1\n'+payload),privateKey).toString('base64url')};}
 function receipt(i:number,changes:Record<string,unknown>={}){
  const {ledgerAcknowledged,...op}=ops[i];const p={...identity,...op,version:1,collectorId,writerPrincipalId:admission.writerPrincipalId,writerSessionId:admission.writerSessionId,admittedAt:admission.operations[i].admittedAt,completedAt:now-1000,recordedAt:now-500,terminalOutcome:'provider-terminal-confirmed',providerEvidenceDigest:hash(30+i),...changes};
  return signed(JSON.stringify(Object.fromEntries(Object.entries(p).sort(([a],[b])=>a<b?-1:a>b?1:0))));
 }
 function review(receipts:unknown,context=admission,source=inventory){return reviewWorkflowWriterCompletionEvidence(source,scope,context,receipts,trust);}
 return {now,trust,admission,receipt,signed,review};
}
test('empty evidence preserves all unresolved operations regardless of ledger acknowledgment',()=>{const f=fixture();const x=f.review([]);assert.deepEqual(x.unresolvedOperationIds,ops.map(o=>o.operationId));assert.equal(x.receipts.length,0);});
test('partial authenticated coverage retains every missing operation',()=>{const f=fixture();const x=f.review([f.receipt(3),f.receipt(0)]);assert.deepEqual(x.receipts.map(r=>r.sequence),[1,4]);assert.deepEqual(x.unresolvedOperationIds,[id(8),id(9)]);assert.ok(Object.isFrozen(x)&&Object.isFrozen(x.receipts)&&Object.isFrozen(x.receipts[0]));});
test('all signed records still do not authorize drain or external writer exclusion',()=>{const f=fixture();const x=f.review(ops.map((_,i)=>f.receipt(i)));assert.deepEqual(x.unresolvedOperationIds,[]);assert.equal(x.physicalDrain,'unverified');assert.equal(x.externalWriters,'unverified');assert.ok(x.receipts.every(r=>/^[a-f0-9]{64}$/.test(r.receiptDigest)));});
test('unknown signing key, altered signature and wrong collector are rejected',()=>{const f=fixture(),g=fixture();assert.throws(()=>f.review([g.receipt(0)]),denied);const r=f.receipt(0);assert.throws(()=>f.review([{...r,payload:r.payload+' '}]),denied);assert.throws(()=>f.review([f.receipt(0,{collectorId:id(99)})]),denied);});
test('every scope, operation and admitted writer identity field is independently bound',()=>{const f=fixture();for(const patch of [{jobId:id(99)},{attemptId:id(99)},{organizationId:id(99)},{reservationId:id(99)},{objectId:id(99)},{destinationId:id(99)},{bindingMode:'byos'},{bindingFingerprint:hash(99)},{transferKind:'single'},{operationId:id(99)},{intentDigest:hash(99)},{sequence:2},{action:'part'},{writerPrincipalId:id(99)},{writerSessionId:id(99)},{admittedAt:f.now-20000}])assert.throws(()=>f.review([f.receipt(0,patch)]),denied);});
test('uncertain, premature, future and unsupported outcomes are not positive evidence',()=>{const f=fixture();for(const patch of [{terminalOutcome:'timeout'},{terminalOutcome:'unknown'},{providerEvidenceDigest:'not-a-digest'},{completedAt:f.now-20000},{recordedAt:f.now-20000},{recordedAt:f.now+60000},{completedAt:NaN}])assert.throws(()=>f.review([f.receipt(0,patch)]),denied);});
test('duplicate or conflicting evidence, unknown fields and alternate JSON encodings fail closed',()=>{const f=fixture(),r=f.receipt(0);for(const rows of [[r,r],[r,f.receipt(0,{providerEvidenceDigest:hash(99)})],[f.receipt(0,{physicalDrain:true})],[f.signed(r.payload.replace('{','{"version":1,'))],[f.signed(r.payload+' ')]])assert.throws(()=>f.review(rows),denied);});
test('incomplete, reordered, sparse or future canonical admission context is rejected',()=>{const f=fixture(),a=f.admission;const sparse=[...a.operations];delete sparse[1];for(const operations of [a.operations.slice(1),[a.operations[1],a.operations[0],...a.operations.slice(2)],sparse,a.operations.map((o,i)=>i===0?{...o,admittedAt:f.now+60000}:o)])assert.throws(()=>f.review([],{...a,operations}),denied);});
test('sparse receipt input cannot hide a supplied record',()=>{const f=fixture(),rows=[f.receipt(0),f.receipt(1)];delete rows[0];assert.throws(()=>f.review(rows),denied);});
test('receipt digest is deterministic and binds the signed evidence',()=>{const f=fixture(),r=f.receipt(0);assert.equal(f.review([r]).receipts[0].receiptDigest,f.review([r]).receipts[0].receiptDigest);assert.notEqual(f.review([r]).receipts[0].receiptDigest,f.review([f.receipt(0,{providerEvidenceDigest:hash(99)})]).receipts[0].receiptDigest);});
test('single put uses the same exact signed evidence contract and remains non-authorizing',()=>{
 const f=fixture(),s:WriterInventoryScope={...scope,transferKind:'single',lastOperationId:ops[0].operationId,lastIntentDigest:ops[0].intentDigest};
 const source={...inventory,transferKind:'single',operations:[{...ops[0],action:'put'}]};
 const context={...f.admission,operations:[f.admission.operations[0]]};
 const x=reviewWorkflowWriterCompletionEvidence(source,s,context,[f.receipt(0,{transferKind:'single',action:'put'})],f.trust);
 assert.equal(x.receipts.length,1);assert.deepEqual(x.unresolvedOperationIds,[]);assert.equal(x.physicalDrain,'unverified');
});
test('oversized signed payload and noncanonical signature encoding fail closed',()=>{
 const f=fixture(),r=f.receipt(0);assert.throws(()=>f.review([f.signed(r.payload+' '.repeat(2048))]),denied);
 assert.throws(()=>f.review([{...r,signature:r.signature+'='}]),denied);
});
