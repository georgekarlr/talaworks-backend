import {test} from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {reviewWriterCheckpointReconciliation} from '../src/storage/workflow-writer-checkpoint-reconciliation.ts';
import type {WriterCheckpointAcceptanceContext} from '../src/storage/workflow-writer-checkpoint-acceptance-review.ts';
import {prepareWriterCompletionTrust,type WriterCompletionCollectorKey,type WriterCompletionTrust} from '../src/storage/workflow-writer-completion-trust.ts';
import type {WriterCheckpointHead} from '../src/storage/workflow-writer-collector-checkpoint.ts';
import type {WriterInventoryScope} from '../src/storage/workflow-writer-drain-inventory.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const hash=(n:number)=>n.toString(16).padStart(64,'0');
const scope:WriterInventoryScope={jobId:id(1),attemptId:id(2),organizationId:id(3),reservationId:id(4),objectId:id(5),destinationId:id(6),bindingMode:'talaworks_managed',bindingFingerprint:hash(1),transferKind:'single',lastOperationId:id(7),lastIntentDigest:hash(7)};
const start=1_800_000_000_000,now=start+200000;
const denied=/WORKFLOW_WRITER_CHECKPOINT_RECONCILIATION_UNVERIFIED/;
const canonical=(p:Record<string,unknown>)=>JSON.stringify(Object.fromEntries(Object.entries(p).sort(([a],[b])=>a<b?-1:a>b?1:0)));
function fixture(){
 const rootPair=generateKeyPairSync('ed25519'),root={rootId:id(30),publicKeyDer:rootPair.publicKey.export({format:'der',type:'spki'})};
 function key(n:number,notBefore=start-1000):WriterCompletionCollectorKey{return {collectorId:id(n),publicKeyDer:generateKeyPairSync('ed25519').publicKey.export({format:'der',type:'spki'}),notBefore,notAfter:now+100000,state:'active'};}
 const a=key(20),b=key(21,start+1000);
 function row(keys:readonly WriterCompletionCollectorKey[],revision:number,acceptedAt:number,previousDigest:string|null,patch:Record<string,unknown>={}){
  const trust:WriterCompletionTrust={requiredRevision:revision,registry:{revision,organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint,keys}};
  const prepared=prepareWriterCompletionTrust(trust,scope,acceptedAt),head:WriterCheckpointHead={revision,digest:prepared.digest,acceptedAt,previousDigest};
  const payload=canonical({...head,version:1,rootId:root.rootId,organizationId:scope.organizationId,destinationId:scope.destinationId,bindingMode:scope.bindingMode,bindingFingerprint:scope.bindingFingerprint,...patch});
  return {head,wire:{...head,canonicalSnapshot:JSON.stringify(prepared.snapshot),payload,signature:sign(null,Buffer.from('talaworks-writer-collector-checkpoint-v1\n'+payload),rootPair.privateKey).toString('base64url')}};
 }
 const first=row([a],1,start,null),second=row([{...a,state:'retired',notAfter:start+1000},b],2,start+1000,first.head.digest),third=row([{...a,state:'revoked',notAfter:start+1000},b],3,start+2000,second.head.digest);
 const context:WriterCheckpointAcceptanceContext={scope,root,approvedGenesis:first.head,expectedHead:second.head};
 const rows=[first.wire,second.wire];
 return {a,b,first,second,third,root,row,key,context,rows};
}
function journal(f:ReturnType<typeof fixture>){return {acceptedHead:f.second.head,pending:{transitionId:id(40),fromHead:f.second.head,proposedRow:f.third.wire}};}
test('stable accepted history matches independent journal without authorizing acceptance',()=>{const f=fixture(),r=reviewWriterCheckpointReconciliation(f.context,{acceptedHead:f.second.head,pending:null},f.rows,now);assert.equal(r.state,'consistent-history');assert.deepEqual(r.acceptedHead,f.second.head);assert.equal(r.pendingHead,null);assert.equal(r.databaseRevision,2);assert.equal(r.acceptanceAuthorized,false);assert.equal(r.automaticRetry,false);assert.equal(r.physicalDrain,'unverified');assert.ok(Object.isFrozen(r));});
test('prepared transition absent in DB remains held, not a safe retry',()=>{const f=fixture(),r=reviewWriterCheckpointReconciliation(f.context,journal(f),f.rows,now);assert.equal(r.state,'held-pending-append');assert.deepEqual(r.acceptedHead,f.second.head);assert.deepEqual(r.pendingHead,f.third.head);assert.equal(r.databaseRevision,2);assert.equal(r.transitionId,id(40));assert.equal(r.automaticRetry,false);assert.equal(r.acceptanceAuthorized,false);});
test('exact committed DB append without journal finalization remains held',()=>{const f=fixture(),r=reviewWriterCheckpointReconciliation(f.context,journal(f),[...f.rows,f.third.wire],now);assert.equal(r.state,'held-pending-finalization');assert.deepEqual(r.acceptedHead,f.second.head);assert.deepEqual(r.pendingHead,f.third.head);assert.equal(r.databaseRevision,3);assert.equal(r.acceptanceAuthorized,false);assert.equal(r.externalWriters,'unverified');});
test('only independently observed finalized head with full history returns consistent review',()=>{const f=fixture(),r=reviewWriterCheckpointReconciliation({...f.context,expectedHead:f.third.head},{acceptedHead:f.third.head,pending:null},[...f.rows,f.third.wire],now);assert.equal(r.state,'consistent-history');assert.equal(r.databaseRevision,3);assert.equal(r.acceptanceAuthorized,false);});
test('unexpected database append without pending transition fails instead of advancing head',()=>{const f=fixture();assert.throws(()=>reviewWriterCheckpointReconciliation(f.context,{acceptedHead:f.second.head,pending:null},[...f.rows,f.third.wire],now),denied);});
test('rolled-back, missing, extra or corrupt accepted history rejects regardless of pending state',()=>{const f=fixture();for(const rows of [[],[f.first.wire],[f.second.wire,f.first.wire],[f.first.wire,{...f.second.wire,signature:f.second.wire.signature+'='}],[...f.rows,f.third.wire,f.third.wire]])assert.throws(()=>reviewWriterCheckpointReconciliation(f.context,journal(f),rows,now),denied);assert.throws(()=>reviewWriterCheckpointReconciliation({...f.context,expectedHead:f.third.head},{acceptedHead:f.third.head,pending:null},f.rows,now),denied);});
test('journal accepted head and predecessor must match the independent expected head',()=>{const f=fixture(),j=journal(f);for(const raw of [{...j,acceptedHead:f.first.head},{...j,acceptedHead:{...f.second.head,acceptedAt:start}},{...j,pending:{...j.pending,fromHead:f.first.head}},{...j,pending:{...j.pending,fromHead:{...f.second.head,extra:true}}}])assert.throws(()=>reviewWriterCheckpointReconciliation(f.context,raw,f.rows,now),denied);});
test('pending proposal cannot replay current, skip revision, or drop historical key',()=>{const f=fixture(),j=journal(f);for(const row of [f.second.wire,f.first.wire,f.row([f.b],3,start+2000,f.second.head.digest).wire,f.row([{...f.a,state:'revoked',notAfter:start+1000},f.b],4,start+2000,f.second.head.digest).wire])assert.throws(()=>reviewWriterCheckpointReconciliation(f.context,{...j,pending:{...j.pending,proposedRow:row}},f.rows,now),denied);});
test('competing valid signed revision and any altered stored bytes reject pending reconciliation',()=>{const f=fixture(),j=journal(f),competing=f.row([{...f.a,state:'retired',notAfter:start+1000},f.b],3,start+2000,f.second.head.digest).wire;for(const row of [competing,{...f.third.wire,canonicalSnapshot:f.third.wire.canonicalSnapshot+' '},{...f.third.wire,payload:f.third.wire.payload+' '},{...f.third.wire,signature:f.third.wire.signature+'='},{...f.third.wire,extra:true}])assert.throws(()=>reviewWriterCheckpointReconciliation(f.context,j,[...f.rows,row],now),denied);});
test('malformed journal or sparse history fail closed',()=>{const f=fixture(),j=journal(f),sparse=[...f.rows,f.third.wire];delete sparse[2];for(const raw of [null,{acceptedHead:f.second.head},{...j,extra:true},{...j,pending:{...j.pending,transitionId:'invalid'}},{...j,pending:{...j.pending,extra:true}}])assert.throws(()=>reviewWriterCheckpointReconciliation(f.context,raw,f.rows,now),denied);assert.throws(()=>reviewWriterCheckpointReconciliation(f.context,j,sparse,now),denied);});
