import {test} from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {reviewWorkflowWriterCompletionEvidence} from '../src/storage/workflow-writer-completion-evidence.ts';
import {planWorkflowWriterCompletionIngestion} from '../src/storage/workflow-writer-completion-ingestion-plan.ts';
import type {WriterInventoryScope} from '../src/storage/workflow-writer-drain-inventory.ts';
import type {WriterCompletionCollectorKey,WriterCompletionTrust} from '../src/storage/workflow-writer-completion-trust.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const hash=(n:number)=>n.toString(16).padStart(64,'0');
const scope:WriterInventoryScope={jobId:id(1),attemptId:id(2),organizationId:id(3),reservationId:id(4),objectId:id(5),destinationId:id(6),bindingMode:'talaworks_managed',bindingFingerprint:hash(1),transferKind:'multipart',lastOperationId:id(8),lastIntentDigest:hash(8)};
const ops=[{operationId:id(7),intentDigest:hash(7),sequence:1,action:'start',ledgerAcknowledged:true},{operationId:id(8),intentDigest:hash(8),sequence:2,action:'part',ledgerAcknowledged:false}];
const {lastOperationId,lastIntentDigest,...identity}=scope;
const inventory={...identity,operations:ops,physicalDrain:'unverified',externalWriters:'unverified'};
const denied=/WORKFLOW_WRITER_(INGESTION|COMPLETION)_UNVERIFIED/;
function fixture(){
 const now=Date.now();
 const admission={writerPrincipalId:id(21),writerSessionId:id(22),operations:ops.map((o,i)=>({operationId:o.operationId,admittedAt:now-20000+i*1000}))};
 function makeKey(n:number){
  const {privateKey,publicKey}=generateKeyPairSync('ed25519');
  const key:WriterCompletionCollectorKey={collectorId:id(n),publicKeyDer:publicKey.export({type:'spki',format:'der'}),notBefore:now-30000,notAfter:now+60000,state:'active'};
  function receipt(i:number,changes:Record<string,unknown>={}){
   const {ledgerAcknowledged,...op}=ops[i];const p={...identity,...op,version:1,collectorId:key.collectorId,writerPrincipalId:admission.writerPrincipalId,writerSessionId:admission.writerSessionId,admittedAt:admission.operations[i].admittedAt,completedAt:now-10000,recordedAt:now-8000,terminalOutcome:'provider-terminal-confirmed',providerEvidenceDigest:hash(30+i),...changes};
   const payload=JSON.stringify(Object.fromEntries(Object.keys(p).sort().map(k=>[k,p[k as keyof typeof p]])));
   return {payload,signature:sign(null,Buffer.from('talaworks-workflow-writer-completion-v1\n'+payload),privateKey).toString('base64url')};
  }
  return {key,receipt};
 }
 const old=makeKey(20),fresh=makeKey(23);
 const registry=(keys:readonly WriterCompletionCollectorKey[],revision=1):WriterCompletionTrust=>({requiredRevision:revision,registry:{revision,keys,organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint}});
 const review=(raw:unknown,trust:WriterCompletionTrust)=>reviewWorkflowWriterCompletionEvidence(inventory,scope,admission,raw,trust);
 const plan=(stored:unknown,incoming:unknown,trust:WriterCompletionTrust)=>planWorkflowWriterCompletionIngestion(inventory,scope,admission,stored,incoming,trust);
 return {now,old,fresh,registry,review,plan};
}
test('active pinned collector verifies exact evidence without authorizing drain',()=>{const f=fixture(),r=f.review([f.old.receipt(0)],f.registry([f.old.key]));assert.equal(r.trustRevision,1);assert.equal(r.receipts[0].eligibleForNewReceipt,true);assert.equal(r.physicalDrain,'unverified');assert.deepEqual(r.unresolvedOperationIds,[id(8)]);});
test('rotation supports historical stored evidence and a new active collector in one plan',()=>{const f=fixture(),a=f.old.receipt(0),before=f.plan([],[a],f.registry([f.old.key]));const retired={...f.old.key,state:'retired' as const,notAfter:f.now-1000};const p=f.plan(before.candidates,[a,f.fresh.receipt(1)],f.registry([retired,f.fresh.key],2));assert.deepEqual(p.replayedOperationIds,[id(7)]);assert.deepEqual(p.candidates.map(r=>r.collector_id),[f.fresh.key.collectorId]);assert.deepEqual(p.unresolvedOperationIds,[]);assert.equal(p.externalWriters,'unverified');});
test('retired collector cannot introduce new backdated evidence',()=>{const f=fixture(),retired={...f.old.key,state:'retired' as const,notAfter:f.now-1000};const t=f.registry([retired]);assert.equal(f.review([f.old.receipt(0)],t).receipts[0].eligibleForNewReceipt,false);assert.throws(()=>f.plan([],[f.old.receipt(0)],t),denied);});
test('expired active key is historical only even when a signed recording timestamp was valid',()=>{const f=fixture(),expired={...f.old.key,notAfter:f.now-1000};const t=f.registry([expired]);assert.equal(f.review([f.old.receipt(0)],t).receipts[0].eligibleForNewReceipt,false);assert.throws(()=>f.plan([],[f.old.receipt(0)],t),denied);});
test('revoked collector denies even exact stored history and replay',()=>{const f=fixture(),a=f.old.receipt(0),p=f.plan([],[a],f.registry([f.old.key]));const t=f.registry([{...f.old.key,state:'revoked'}],2);assert.throws(()=>f.plan(p.candidates,[],t),denied);assert.throws(()=>f.plan(p.candidates,[a],t),denied);});
test('registry revision must match independently expected revision',()=>{const f=fixture(),t=f.registry([f.old.key],2);assert.throws(()=>f.review([],{...t,requiredRevision:3}),denied);assert.throws(()=>f.review([],{...t,requiredRevision:0}),denied);});
test('trust is bound to organization and exact destination binding',()=>{const f=fixture(),t=f.registry([f.old.key]);for(const patch of [{organizationId:id(99)},{destinationId:id(99)},{bindingMode:'byos' as const},{bindingFingerprint:hash(99)}])assert.throws(()=>f.review([],{...t,registry:{...t.registry,...patch}}),denied);});
test('duplicate collector IDs or public keys cannot be relabeled after revocation',()=>{const f=fixture();for(const keys of [[f.old.key,{...f.fresh.key,collectorId:f.old.key.collectorId}],[f.old.key,{...f.old.key,collectorId:id(99),state:'revoked' as const}]])assert.throws(()=>f.review([],f.registry(keys)),denied);});
test('wrong signature key, unknown collector and issuance outside validity window fail',()=>{const f=fixture(),t=f.registry([f.old.key,f.fresh.key]);for(const r of [f.old.receipt(0,{collectorId:f.fresh.key.collectorId}),f.old.receipt(0,{collectorId:id(99)}),f.old.receipt(0,{recordedAt:f.old.key.notBefore-1}),f.old.receipt(0,{recordedAt:f.now+1000})])assert.throws(()=>f.review([r],t),denied);const bounded=f.registry([{...f.old.key,notAfter:f.now-8000}]);assert.throws(()=>f.review([f.old.receipt(0)],bounded),denied);});
test('malformed, sparse, unsupported and legacy single-pin registry inputs fail closed',()=>{const f=fixture(),t=f.registry([f.old.key]),sparse=[f.old.key,f.fresh.key];delete sparse[0];for(const keys of [[],sparse,[{...f.old.key,publicKeyDer:new Uint8Array(44)}],[{...f.old.key,notAfter:f.old.key.notBefore}],[{...f.old.key,state:'retired' as const}],Array.from({length:17},(_,i)=>({...f.old.key,collectorId:id(100+i)}))])assert.throws(()=>f.review([],f.registry(keys)),denied);assert.throws(()=>f.review([],f.old.key as unknown as WriterCompletionTrust),denied);assert.throws(()=>f.review([],{...t,registry:{...t.registry,extra:true}} as WriterCompletionTrust),denied);});
test('a valid new key cannot replace an existing immutable receipt',()=>{const f=fixture(),t=f.registry([f.old.key,f.fresh.key]),p=f.plan([],[f.old.receipt(0)],t);assert.throws(()=>f.plan(p.candidates,[f.fresh.receipt(0)],t),denied);});
test('ingestion review carries exact registry revision and digest',()=>{const f=fixture(),t=f.registry([f.old.key]),r=f.review([f.old.receipt(0)],t),p=f.plan([],[f.old.receipt(0)],t);assert.equal(p.trustRevision,r.trustRevision);assert.equal(p.trustDigest,r.trustDigest);assert.match(p.trustDigest,/^[a-f0-9]{64}$/);});
