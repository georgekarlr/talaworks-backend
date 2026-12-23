import {test} from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {verifyWriterCollectorCheckpoint,planAnchoredWriterCompletionIngestion,type WriterCheckpointHead} from '../src/storage/workflow-writer-collector-checkpoint.ts';
import {prepareWriterCompletionTrust,type WriterCompletionTrust} from '../src/storage/workflow-writer-completion-trust.ts';
import type {WriterInventoryScope} from '../src/storage/workflow-writer-drain-inventory.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const hash=(n:number)=>n.toString(16).padStart(64,'0');
const scope:WriterInventoryScope={jobId:id(1),attemptId:id(2),organizationId:id(3),reservationId:id(4),objectId:id(5),destinationId:id(6),bindingMode:'talaworks_managed',bindingFingerprint:hash(1),transferKind:'single',lastOperationId:id(7),lastIntentDigest:hash(7)};
const denied=/WORKFLOW_WRITER_(CHECKPOINT|COMPLETION)_UNVERIFIED/;
function fixture(revision=1){
 const now=Date.now(),acceptedAt=now-1000,collector=generateKeyPairSync('ed25519'),authority=generateKeyPairSync('ed25519');
 const root={rootId:id(30),publicKeyDer:authority.publicKey.export({type:'spki',format:'der'})};
 const trust:WriterCompletionTrust={requiredRevision:revision,registry:{revision,organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint,keys:[{collectorId:id(20),publicKeyDer:collector.publicKey.export({type:'spki',format:'der'}),notBefore:now-10000,notAfter:now+10000,state:'active'}]}};
 const head:WriterCheckpointHead={revision,digest:prepareWriterCompletionTrust(trust,scope,acceptedAt).digest,acceptedAt,previousDigest:revision===1?null:hash(98)};
 const fields={...head,version:1,rootId:root.rootId,organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint};
 const signed=(payload:string)=>({payload,signature:sign(null,Buffer.from('talaworks-writer-collector-checkpoint-v1\n'+payload),authority.privateKey).toString('base64url')});
 const envelope=(patch:Record<string,unknown>={})=>signed(JSON.stringify(Object.fromEntries(Object.entries({...fields,...patch}).sort(([a],[b])=>a<b?-1:a>b?1:0))));
 const verify=(e:unknown=envelope(),h=head,t=trust,r=root)=>verifyWriterCollectorCheckpoint(scope,t,e,h,r,now);
 const {lastOperationId,lastIntentDigest,...identity}=scope;
 const operation={operationId:lastOperationId,intentDigest:lastIntentDigest,sequence:1,action:'put'};
 const inventory={...identity,operations:[{...operation,ledgerAcknowledged:false}],physicalDrain:'unverified',externalWriters:'unverified'};
 const admission={writerPrincipalId:id(21),writerSessionId:id(22),operations:[{operationId:lastOperationId,admittedAt:now-5000}]};
 const receiptFields={...identity,...operation,collectorId:id(20),writerPrincipalId:admission.writerPrincipalId,writerSessionId:admission.writerSessionId,admittedAt:now-5000,completedAt:now-2000,recordedAt:now-1500,version:1,terminalOutcome:'provider-terminal-confirmed',providerEvidenceDigest:hash(40)};
 const payload=JSON.stringify(Object.fromEntries(Object.entries(receiptFields).sort(([a],[b])=>a<b?-1:a>b?1:0)));
 const receipt={payload,signature:sign(null,Buffer.from('talaworks-workflow-writer-completion-v1\n'+payload),collector.privateKey).toString('base64url')};
 return {now,root,trust,head,envelope,signed,verify,inventory,admission,receipt};
}
test('root signed genesis and later checkpoint bind exact canonical snapshot',()=>{for(const n of [1,2]){const f=fixture(n),a=f.verify();assert.deepEqual(a.head,f.head);assert.equal(a.canonicalSnapshot,JSON.stringify(prepareWriterCompletionTrust(f.trust,scope,f.head.acceptedAt).snapshot));assert.equal(a.physicalDrain,'unverified');assert.ok(Object.isFrozen(a)&&Object.isFrozen(a.head));}});
test('valid older signed head cannot match independently expected newer head',()=>{const f=fixture();assert.throws(()=>f.verify(f.envelope(),{...f.head,revision:2,previousDigest:f.head.digest,digest:hash(99)}),denied);});
test('wrong root, altered signature and collector root overlap reject',()=>{const f=fixture(),g=fixture(),e=f.envelope();assert.throws(()=>f.verify(e,f.head,f.trust,g.root),denied);assert.throws(()=>f.verify({...e,signature:e.signature+'='}),denied);const overlap={...f.trust,registry:{...f.trust.registry,keys:[{...f.trust.registry.keys[0],publicKeyDer:f.root.publicKeyDer}]}};assert.throws(()=>f.verify(e,f.head,overlap),denied);});
test('all signed scope and head fields must match',()=>{const f=fixture();for(const patch of [{organizationId:id(99)},{destinationId:id(99)},{bindingFingerprint:hash(99)},{bindingMode:'byos'},{digest:hash(99)},{revision:2},{acceptedAt:f.now},{rootId:id(99)},{previousDigest:hash(99)},{version:2}])assert.throws(()=>f.verify(f.envelope(patch)),denied);});
test('canonical encoding excludes duplicate fields and unexpected attributes',()=>{const f=fixture(),e=f.envelope();for(const r of [f.signed(e.payload+' '),f.signed(e.payload.replace('{','{"version":1,')),f.envelope({extra:true}),{...e,extra:true},f.signed('x'.repeat(2049))])assert.throws(()=>f.verify(r),denied);});
test('head must have valid time and predecessor geometry',()=>{const f=fixture(2);for(const p of [{acceptedAt:f.now+1},{revision:0},{previousDigest:null},{previousDigest:f.head.digest},{digest:'invalid'}])assert.throws(()=>f.verify(f.envelope(p),{...f.head,...p}),denied);});
test('signed checkpoint cannot authenticate modified registry state',()=>{const f=fixture();const t={...f.trust,registry:{...f.trust.registry,keys:[{...f.trust.registry.keys[0],state:'revoked' as const}]}};assert.throws(()=>f.verify(f.envelope(),f.head,t),denied);});
test('anchored planner composes signed receipt review without granting authority',()=>{const f=fixture();const out=planAnchoredWriterCompletionIngestion(f.inventory,scope,f.admission,[],[f.receipt],f.trust,f.envelope(),f.head,f.root);assert.equal(out.plan.candidates.length,1);assert.equal(out.plan.trustDigest,out.anchor.head.digest);assert.equal(out.plan.physicalDrain,'unverified');assert.equal(out.plan.externalWriters,'unverified');assert.throws(()=>planAnchoredWriterCompletionIngestion(f.inventory,scope,f.admission,[],[f.receipt],f.trust,f.envelope(),{...f.head,digest:hash(99)},f.root),denied);});
test('even a correctly root-signed registry cannot reuse the root ID or public key as collector',()=>{
 const f=fixture();for(const patch of [{collectorId:f.root.rootId},{publicKeyDer:f.root.publicKeyDer}]){
  const t={...f.trust,registry:{...f.trust.registry,keys:[{...f.trust.registry.keys[0],...patch}]}};
  const h={...f.head,digest:prepareWriterCompletionTrust(t,scope,f.head.acceptedAt).digest};
  assert.throws(()=>f.verify(f.envelope({digest:h.digest}),h,t),denied);
 }
});
