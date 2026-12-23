import {test} from 'node:test';
import assert from 'node:assert/strict';
import {parseWorkflowWriterDrainInventory,type WriterInventoryScope} from '../src/storage/workflow-writer-drain-inventory.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const hash=(n:number)=>n.toString(16).padStart(64,'0');
const scope:WriterInventoryScope={jobId:id(1),attemptId:id(2),organizationId:id(3),reservationId:id(4),objectId:id(5),destinationId:id(6),bindingMode:'talaworks_managed',bindingFingerprint:hash(1),transferKind:'multipart',lastOperationId:id(10),lastIntentDigest:hash(10)};
const op=(n:number,action:string,ledgerAcknowledged:boolean)=>({operationId:id(n+6),intentDigest:hash(n+6),sequence:n,action,ledgerAcknowledged});
const full=[op(1,'start',true),op(2,'part',true),op(3,'part',true),op(4,'finish',false)];
function wire(s:WriterInventoryScope,operations:unknown[]){const {lastOperationId,lastIntentDigest,...identity}=s;return {...identity,operations,physicalDrain:'unverified',externalWriters:'unverified'};}
const denied=/WORKFLOW_WRITER_INVENTORY_UNVERIFIED/;
test('all admitted multipart spends are retained including uncertain writes',()=>{
 const x=parseWorkflowWriterDrainInventory(wire(scope,full),scope);
 assert.deepEqual(x.operations,full);assert.equal(x.physicalDrain,'unverified');assert.equal(x.externalWriters,'unverified');
});
test('every ledger observation still cannot establish physical drain',()=>{
 const x=parseWorkflowWriterDrainInventory(wire(scope,full.map(o=>({...o,ledgerAcknowledged:true}))),scope);
 assert.equal(x.physicalDrain,'unverified');assert.equal(x.externalWriters,'unverified');
});
test('a single put and each valid multipart prefix preserve unacknowledged spends',()=>{
 const single={...scope,transferKind:'single' as const,lastOperationId:id(7),lastIntentDigest:hash(7)};
 assert.deepEqual(parseWorkflowWriterDrainInventory(wire(single,[op(1,'put',false)]),single).operations,[op(1,'put',false)]);
 for(let n=1;n<=4;n++){
  const rows=full.slice(0,n).map(o=>({...o,ledgerAcknowledged:false}));
  const s={...scope,lastOperationId:rows[n-1].operationId,lastIntentDigest:rows[n-1].intentDigest};
  assert.equal(parseWorkflowWriterDrainInventory(wire(s,rows),s).operations.length,n);
 }
});
test('cross-scope inventory and physical binding changes fail closed',()=>{
 for(const k of ['jobId','attemptId','organizationId','reservationId','objectId','destinationId','bindingMode','bindingFingerprint','transferKind']){
  const v=wire(scope,full);assert.throws(()=>parseWorkflowWriterDrainInventory({...v,[k]:k==='bindingMode'?'byos':k==='transferKind'?'single':k==='bindingFingerprint'?hash(99):id(99)},scope),denied);
 }
});
test('gaps, reordered spends, duplicate IDs and wrong actions are rejected',()=>{
 for(const rows of [[],full.slice(1),[full[1],full[0],...full.slice(2)],[...full,{...full[3],sequence:5}],full.map((o,i)=>i===1?{...o,operationId:full[0].operationId}:o),full.map((o,i)=>i===1?{...o,action:'finish'}:o),full.map((o,i)=>i===1?{...o,sequence:3}:o)])assert.throws(()=>parseWorkflowWriterDrainInventory(wire(scope,rows),scope),denied);
});
test('latest job operation and digest must match independently expected scope',()=>{
 for(const s of [{...scope,lastOperationId:id(99)},{...scope,lastIntentDigest:hash(99)}])assert.throws(()=>parseWorkflowWriterDrainInventory(wire(scope,full),s),denied);
});
test('positive authority assertions, provider coordinates and malformed rows are rejected',()=>{
 for(const changes of [{physicalDrain:'verified'},{externalWriters:'excluded'},{fenced:true},{providerId:'private'},{operations:full.map(o=>({...o,providerId:'private'}))},{operations:full.map(o=>({...o,ledgerAcknowledged:1}))}])assert.throws(()=>parseWorkflowWriterDrainInventory({...wire(scope,full),...changes},scope),denied);
});
test('validated inventory is an immutable normalized copy',()=>{
 const rows=full.map(o=>({...o}));const v=parseWorkflowWriterDrainInventory(wire(scope,rows),scope);rows[0].ledgerAcknowledged=false;
 assert.equal(v.operations[0].ledgerAcknowledged,true);assert.ok(Object.isFrozen(v)&&Object.isFrozen(v.operations)&&Object.isFrozen(v.operations[0]));
});
test('sparse input cannot hide an admitted operation',()=>{
 const rows=[...full];delete rows[1];
 assert.throws(()=>parseWorkflowWriterDrainInventory(wire(scope,rows),scope),denied);
});
