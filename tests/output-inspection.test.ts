import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import test from 'node:test';
import {createOutputInspection} from '../src/storage/output-inspection.ts';

const jobId=randomUUID();
const signal=()=>new AbortController().signal;

test('only a live approved job can start an inspection',async()=>{
 let calls=0;
 for(const status of ['requested','expired-held','opened-held','observed-held']){
  const run=createOutputInspection({load:async()=>({jobId,status}),inspect:async()=>{calls++;}});
  assert.deepEqual(await run(jobId,signal()),{status});
 }
 assert.equal(calls,0);
});

test('unknown, mismatched and overbroad state never starts provider work',async()=>{
 let calls=0;
 for(const row of [null,{jobId,status:'released'},{jobId:randomUUID(),status:'approved'},
  {jobId,status:'approved',objectId:randomUUID()}]){
  const run=createOutputInspection({load:async()=>row,inspect:async()=>{calls++;}});
  await assert.rejects(run(jobId,signal()),/OUTPUT_INSPECTION_UNCONFIRMED/);
 }
 assert.equal(calls,0);
});

test('lost replies are resolved from a durable result only',async()=>{
 for(const status of ['observed-held','opened-held','expired-held','approved']){
  let reads=0,calls=0;
  const run=createOutputInspection({
   load:async()=>({jobId,status:++reads===1?'approved':status}),
   inspect:async()=>{calls++;throw Error('transport unavailable');}
  });
  if(status==='approved')await assert.rejects(run(jobId,signal()),/OUTPUT_INSPECTION_UNCONFIRMED/);
  else assert.deepEqual(await run(jobId,signal()),{status});
  assert.equal(reads,2);
  assert.equal(calls,1);
 }
});

test('a successful transport response cannot override a failed status check',async()=>{
 let reads=0;
 const run=createOutputInspection({
  load:async()=>{if(++reads===2)throw Error('private failure');return {jobId,status:'approved'};},
  inspect:async()=>({status:'observed-held'})
 });
 await assert.rejects(run(jobId,signal()),/^Error: OUTPUT_INSPECTION_UNCONFIRMED$/);
});

test('abort stops the next call before or after opening the job',async()=>{
 for(const stop of ['initial','read','inspect']){
  const controller=new AbortController();
  let reads=0,calls=0;
  if(stop==='initial')controller.abort();
  const run=createOutputInspection({
   load:async()=>{reads++;if(stop==='read')controller.abort();return {jobId,status:'approved'};},
   inspect:async()=>{calls++;controller.abort();}
  });
  await assert.rejects(run(jobId,controller.signal),/OUTPUT_INSPECTION_UNCONFIRMED/);
  assert.equal(reads,stop==='initial'?0:1);
  assert.equal(calls,stop==='inspect'?1:0);
 }
});
