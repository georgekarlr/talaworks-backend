import test from 'node:test';
import assert from 'node:assert/strict';
import {fencingScopeKey,reviewFencingJournal} from '../src/storage/workflow-writer-fencing-model.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const hash='a'.repeat(64),proof='b'.repeat(64);
const scope={organizationId:id(1),objectId:id(2),destinationId:id(3),mode:'byos',fingerprint:hash};
const scopeKey=fencingScopeKey(scope),writer={operationId:id(4),requestDigest:hash},binding={fenceId:id(5),jobId:id(6),actorId:id(7),sessionId:id(8)};
const e=(sequence:number,epoch:number,kind:string,data:Record<string,unknown>)=>({scopeKey,sequence,epoch,kind,...data});
const admit=e(1,1,'admit',{...writer,role:'d3-workflow',operationClass:'upload-token'});
const dispatch=e(2,1,'dispatch',writer),begin=e(3,1,'begin-fence',binding);
const confirm=(sequence:number)=>e(sequence,2,'confirm-fenced',{...binding,coverageDigest:proof});
const review=(events:readonly unknown[])=>reviewFencingJournal(scope,events);
const rejects=(events:readonly unknown[])=>assert.throws(()=>review(events),/WRITER_FENCE_MODEL_INVALID/);
test('empty journal and replay snapshots are immutable',()=>{
 assert.equal(review([]).state,'open');const v=review([admit,dispatch]);assert.equal(v.outstanding,1);assert.equal(v.writers[0].state,'dispatched');assert.ok(Object.isFrozen(v)&&Object.isFrozen(v.writers)&&Object.isFrozen(v.writers[0]));assert.deepEqual(review(JSON.parse(JSON.stringify([admit,dispatch]))),v);
});
test('exact scope, sequence, epoch and shapes required',()=>{
 rejects([{...admit,scopeKey:fencingScopeKey({...scope,organizationId:id(99)})}]);rejects([{...admit,sequence:2}]);rejects([{...admit,epoch:2}]);rejects([{...admit,extra:true}]);rejects([{...admit,requestDigest:'bad'}]);rejects([{...admit,role:'external'}]);
});
test('duplicate admission and repeated dispatch denied',()=>{
 rejects([admit,{...admit,sequence:2}]);rejects([admit,dispatch,{...dispatch,sequence:3}]);rejects([admit,{...dispatch,requestDigest:proof}]);
});
test('fence wins against admission or dispatch; old epoch denied',()=>{
 const f=e(2,1,'begin-fence',binding);assert.equal(review([admit,f]).epoch,2);
 rejects([admit,f,{...dispatch,sequence:3,epoch:2}]);rejects([admit,f,{...dispatch,sequence:3}]);rejects([admit,f,{...admit,sequence:3,epoch:2,operationId:id(99)}]);
 rejects([admit,f,confirm(3)]);
});
test('uncertain write survives restart and blocks fence until positive closure',()=>{
 const u=e(3,1,'uncertain',writer),f=e(4,1,'begin-fence',binding),history=[admit,dispatch,u,f];
 assert.equal(review(JSON.parse(JSON.stringify(history))).outstanding,1);rejects([...history,confirm(5)]);
 rejects([...history,e(5,2,'never-dispatched',{...writer,evidenceDigest:proof})]);rejects([...history,e(5,2,'dispatch',writer)]);
 const c=e(5,2,'conclude',{...writer,evidenceDigest:proof});assert.equal(review([...history,c,confirm(6)]).state,'fenced');
});
test('admitted permit requires explicit never-dispatched evidence',()=>{
 const f=e(2,1,'begin-fence',binding),c=e(3,2,'never-dispatched',{...writer,evidenceDigest:proof});
 rejects([admit,f,confirm(3)]);rejects([admit,f,{...c,kind:'conclude'}]);rejects([admit,f,{...c,evidenceDigest:''}]);
 assert.equal(review([admit,f,c,confirm(4)]).outstanding,0);
});
test('no boolean coverage claim or different fence, job, or session',()=>{
 const c=e(4,2,'conclude',{...writer,evidenceDigest:proof}),history=[admit,dispatch,begin,c];
 rejects([...history,{...confirm(5),coverageDigest:true}]);for(const key of ['fenceId','jobId','actorId','sessionId'])rejects([...history,{...confirm(5),[key]:id(99)}]);
});
test('spend is single-use and terminal receipt must match exact spend',()=>{
 const c=e(4,2,'conclude',{...writer,evidenceDigest:proof}),history=[admit,dispatch,begin,c,confirm(5)],spend=e(6,2,'record-spend',{...binding,operationId:id(9),intentDigest:hash}),terminal=e(7,2,'record-terminal',{...binding,operationId:id(9),intentDigest:hash,terminalDigest:proof});
 rejects([...history,{...terminal,sequence:6}]);rejects([...history,{...spend,operationId:writer.operationId}]);rejects([...history,spend,{...spend,sequence:7}]);rejects([...history,spend,{...terminal,intentDigest:proof}]);
 assert.equal(review([...history,spend]).state,'fenced');const result=review([...history,spend,terminal]);assert.equal(result.state,'terminal');assert.ok(Object.isFrozen(result.fence)&&Object.isFrozen(result.spend));rejects([...history,spend,terminal,{...admit,sequence:8,epoch:2}]);
});
test('all writer families and classes retain outstanding permits until evidence',()=>{
 for(const role of ['d2-applicant','d2-output','d3-workflow','maintenance'])for(const operationClass of ['upload-token','single-upload','multipart-start','multipart-part','multipart-finish','multipart-cancel','delete-version']){
  const a={...admit,role,operationClass},f=e(2,1,'begin-fence',binding);assert.equal(review([a,f]).outstanding,1);rejects([a,f,confirm(3)]);
 }
});
