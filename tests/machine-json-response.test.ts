import test from 'node:test';
import assert from 'node:assert/strict';
import {machineJsonRequest} from '../src/storage/machine-json-response.ts';
const url='https://example.supabase.co/rest/v1/rpc/fixture';
const error={message:'ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE'};
const call=(r:Response,limit=32,signal=new AbortController().signal)=>machineJsonRequest(async()=>r,url,{method:'POST'},limit,signal);
test('exact and unknown-length JSON decode with fatal UTF-8 and strict length bounds',async()=>{
 const text='{"x":"界"}',bytes=new TextEncoder().encode(text);
 for(const headers of [{'content-type':'application/json','content-length':String(bytes.length)},{'content-type':'application/json'}]){
  assert.deepEqual(await call(new Response(bytes,{headers})),{x:'界'});
 }
 for(const len of ['0','1',String(bytes.length+1),'33','01','1, 2','9007199254740993']){
  await assert.rejects(call(new Response(bytes,{headers:{'content-type':'application/json','content-length':len}})),error);
 }
 await assert.rejects(call(new Response(Uint8Array.of(34,255,34),{headers:{'content-type':'application/json'}})),error);
 await assert.rejects(call(new Response('x'.repeat(33),{headers:{'content-type':'application/json'}})),error);
 await assert.rejects(call(new Response('true',{headers:{'content-type':'text/plain'}})),error);
});
test('stalled body aborts and cancels without waiting on provider cancellation',async()=>{
 const c=new AbortController();let cancelled=0,entered!:()=>void;
 const started=new Promise<void>(r=>{entered=r;});
 const stream=new ReadableStream<Uint8Array>({pull(){entered();return new Promise<void>(()=>{});},cancel(){cancelled++;return new Promise<void>(()=>{});}});
 const pending=call(new Response(stream,{headers:{'content-type':'application/json'}}),32,c.signal);
 await started;c.abort();await assert.rejects(pending,error);assert.equal(cancelled,1);
});
test('fetch that ignores deadline rejects, then discards late response without retry',async()=>{
 const c=new AbortController();let calls=0,cancelled=0,entered!:()=>void,deliver!:(r:Response)=>void;
 const started=new Promise<void>(r=>{entered=r;});
 const pending=machineJsonRequest(async(_url,init)=>{calls++;assert.equal(init?.signal,c.signal);assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');entered();return new Promise<Response>(r=>{deliver=r;});},url,{},32,c.signal);
 await started;c.abort();await assert.rejects(pending,error);
 deliver(new Response(new ReadableStream({cancel(){cancelled++;}}),{headers:{'content-type':'application/json'}}));
 await new Promise<void>(r=>setImmediate(r));assert.equal(cancelled,1);assert.equal(calls,1);
});
test('non-success response cancellation cannot stall rejection; pre-abort never fetches',async()=>{
 let cancelled=0;const stream=new ReadableStream({cancel(){cancelled++;return new Promise<void>(()=>{});}});
 await assert.rejects(call(new Response(stream,{status:429})),error);assert.equal(cancelled,1);
 const c=new AbortController();c.abort();let calls=0;
 await assert.rejects(machineJsonRequest(async()=>{calls++;return Response.json(true);},url,{},32,c.signal),error);assert.equal(calls,0);
});
test('excessive zero-length chunks fail closed and cancel',async()=>{
 let pulls=0,cancelled=0;
 const stream=new ReadableStream<Uint8Array>({pull(controller){pulls++;controller.enqueue(new Uint8Array());},cancel(){cancelled++;}},{highWaterMark:0});
 await assert.rejects(call(new Response(stream,{headers:{'content-type':'application/json'}})),error);
 assert.equal(pulls,65536);assert.equal(cancelled,1);
});
