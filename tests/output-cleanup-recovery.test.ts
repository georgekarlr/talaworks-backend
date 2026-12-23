import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {createRenewedOutputCleanupStart,createOutputCleanupStart,createOutputCleanupRecovery} from '../src/storage/output-cleanup-recovery.ts';
import type {SpentRemoval} from '../src/storage/exact-version-removal.ts';

const job=randomUUID(),dispatch=randomUUID(),ref='writer-review';
const target:SpentRemoval={jobId:job,dispatchId:dispatch,attemptId:randomUUID(),destinationId:randomUUID(),
 objectId:randomUUID(),mode:'talaworks_managed',fingerprint:'a'.repeat(64),generation:'version_1',
 bytes:123,expiresAt:Date.now()+60000};
const {expiresAt,...scope}=target;
const check={...scope,inspectUntil:expiresAt,state:'acknowledged',acknowledgedAt:new Date().toISOString()};
const signal=()=>new AbortController().signal;

test('lost checkpoint reply does not record unknown or repeat a deletion',async()=>{
 const trace:string[]=[];
 const run=createOutputCleanupStart({
  spend:async()=>{trace.push('spend');return target;},
  remove:async()=>{trace.push('delete');return true;},
  acknowledge:async()=>{trace.push('checkpoint');throw Error('Lost reply');},
  unknown:async()=>{trace.push('unknown');}
 });
 await assert.rejects(run(job,ref,signal()),/Lost reply/);
 assert.deepEqual(trace,['spend','delete','checkpoint']);
});

test('an expired spend is held and never sent to storage',async()=>{
 let unknown=0,deletes=0;
 const run=createOutputCleanupStart({
  spend:async()=>({...target,expiresAt:0}),
  remove:async()=>{deletes++;return false;},
  acknowledge:async()=>assert.fail('unexpected checkpoint'),
  unknown:async()=>{unknown++;},
 });
 const result=await run(job,ref,signal());
 assert.equal(result.status,'unknown');
 assert.equal(unknown,1);
 assert.equal(deletes,0);
});

test('a canceled recheck cannot settle even when inspection reports absence',async()=>{
 const c=new AbortController();
 const recover=createOutputCleanupRecovery({
  load:async()=>check,inspect:async()=>{c.abort();return 'absent';},
  settle:async()=>assert.fail('unexpected settlement')
 });
 assert.deepEqual(await recover(job,dispatch,ref,c.signal),{status:'held'});
});

test('mismatched or malformed records never reach inventory or settlement',async()=>{
 for(const patch of [{jobId:randomUUID()},{dispatchId:randomUUID()},{attemptId:''},{generation:''},
  {bytes:0},{expiresAt},{mode:'other'},{fingerprint:'invalid'},{state:'unknown'},{acknowledgedAt:null},
  {state:'unconfirmed'},{state:'released'}]){
  const recover=createOutputCleanupRecovery({
   load:async()=>({...check,...patch}),inspect:async()=>assert.fail('unexpected inspection'),
   settle:async()=>assert.fail('unexpected settlement')
  });
  await assert.rejects(recover(job,dispatch,ref,signal()),/OUTPUT_CLEANUP_UNCONFIRMED/);
 }
});

test('a completed receipt is scoped to the original job and dispatch',async()=>{
 const recover=createOutputCleanupRecovery({
  load:async()=>({jobId:job,dispatchId:dispatch,state:'released'}),
  inspect:async()=>assert.fail('unexpected inspection'),settle:async()=>assert.fail('unexpected settlement')
 });
 await assert.rejects(recover(job,randomUUID(),ref,signal()),/OUTPUT_CLEANUP_UNCONFIRMED/);
 assert.deepEqual(await recover(job,dispatch,ref,signal()),{status:'released'});
});

test('invalid or expired renewal receipts never reach dispatch',async()=>{
 let spends=0;
 const start=createRenewedOutputCleanupStart({
  spendRenewed:async()=>{spends++;return target;},remove:async()=>false,
  acknowledge:async()=>assert.fail(),unknown:async()=>assert.fail()
 });
 const receipt={jobId:job,approvalId:randomUUID(),expiresAt};
 for(const patch of [{jobId:randomUUID()},{approvalId:null},{approvalId:job},{expiresAt:Date.now()-1},
   {expiresAt:String(expiresAt)},{extra:true}]){
  await assert.rejects(start(job,ref,{...receipt,...patch},signal()),/OUTPUT_CLEANUP_UNCONFIRMED/);
 }
 assert.equal(spends,0);
});

test('a renewed worker requires the dispatch expiry from the reviewed decision',async()=>{
 const approvalId=randomUUID();
 const trace:string[]=[];
 const start=createRenewedOutputCleanupStart({
  spendRenewed:async(id,writer,key)=>{assert.deepEqual([id,writer,key],[job,ref,approvalId]);trace.push('spend');return target;},
  remove:async()=>{trace.push('delete');return true;},
  acknowledge:async()=>{trace.push('ack');},unknown:async()=>{trace.push('unknown');}
 });
 await assert.rejects(start(job,ref,{jobId:job,approvalId,expiresAt:expiresAt+1},signal()),/OUTPUT_CLEANUP_UNCONFIRMED/);
 assert.deepEqual(trace,['spend']);
});
