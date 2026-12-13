import test from 'node:test';
import assert from 'node:assert/strict';
import {createBillingReviewService,projectBillingReviewQuote} from '../src/http/billing-review-service.ts';
import {parseBillingReviewCommand,type ReviewQuoteCommand} from '../src/http/billing-review-contract.ts';
import {createApp} from '../src/http/app.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const raw={kind:'quote',organizationId:id(1),accountId:id(2),contractId:id(3),requestId:id(4),additionalDatabaseGb:5,managedStorageTb:1,interval:'annual'};
const quote=parseBillingReviewCommand(raw) as ReviewQuoteCommand;
const time=Date.parse('2026-12-13T00:00:00.000Z');
const result={draftId:id(9),pricingVersion:'2026.12-standard-v1',currency:'USD',billableMembers:2,additionalDatabaseGb:5,managedStorageTb:1,interval:'annual',baseMonthlyCents:2900,additionalMembersMonthlyCents:100,databaseMonthlyCents:500,managedStorageMonthlyCents:1000,monthlyTotalCents:4500,intervalTotalCents:54000,includedDatabaseGb:1,totalDatabaseGb:6,expiresAt:'2026-12-13T00:15:00.000Z'};
const actor={principalId:id(5),sessionId:id(6)};
test('review service binds only verified actor and projects authoritative non-payable quote',async()=>{
 const service=createBillingReviewService({async runCommitted(a,c){assert.deepEqual(a,actor);assert.ok(Object.isFrozen(a));assert.deepEqual(c,quote);return result;}},()=>time);
 const out=await service.execute(raw,async()=>actor,new AbortController().signal);
 assert.equal(out.draftId,id(9));assert.equal(out.payable,false);assert.equal(out.status,'review-draft');assert.ok('monthlyTotalCents' in out);assert.equal(out.monthlyTotalCents,4500);assert.equal(Object.hasOwn(out,'principalId'),false);
});
test('quote projection rejects untrusted price, scope, extra identity and expiration',()=>{
 for(const patch of [{staffIds:[id(2)]},{payable:true},{monthlyTotalCents:1},{billableMembers:10001},{additionalDatabaseGb:6},{interval:'monthly'},{pricingVersion:'other'},{currency:'PHP'},{expiresAt:'2026-12-13T00:00:00.000Z'},{expiresAt:'2026-12-13T00:16:00.000Z'}])assert.throws(()=>projectBillingReviewQuote(quote,{...result,...patch},time));
});
test('denied or cancelled identity never reaches transaction port; ambiguous failure is not retried',async()=>{
 let calls=0;
 const service=createBillingReviewService({async runCommitted(){calls++;throw Error('ambiguous outcome');}},()=>time);
 const signal=new AbortController();
 await assert.rejects(service.execute({...raw,principalId:id(5)},async()=>actor,signal.signal));
 await assert.rejects(service.execute(raw,async()=>({principalId:'wrong',sessionId:id(6)}),signal.signal));
 await assert.rejects(service.execute(raw,async()=>{throw Error('denied');},signal.signal));
 assert.equal(calls,0);
 await assert.rejects(service.execute(raw,async()=>actor,signal.signal));assert.equal(calls,1);
 signal.abort();await assert.rejects(service.execute(raw,async()=>actor,signal.signal));assert.equal(calls,1);
});
test('review invoice projection rejects activation and unknown result fields',async()=>{
 const cmd={kind:'confirm-invoice',organizationId:id(1),accountId:id(2),requestId:id(4),quoteId:id(9),confirm:true};
 const signal=new AbortController().signal;
 const service=createBillingReviewService({async runCommitted(){return {draftId:id(8)};}},()=>time);
 assert.equal((await service.execute(cmd,async()=>actor,signal)).payable,false);
 const bad=createBillingReviewService({async runCommitted(){return {draftId:id(8),paid:true};}});
 await assert.rejects(bad.execute(cmd,async()=>actor,signal));
});
test('reserved billing review route stays unavailable without calling an upstream',async()=>{
 let called=0;
 const server=createApp(undefined,async()=>{called++;throw Error('unexpected upstream');});
 await new Promise<void>(resolve=>server.listen(0,'127.0.0.1',resolve));
 try{
  const address=server.address();assert.ok(address&&typeof address!=='string');
  const r=await fetch('http://127.0.0.1:'+address.port+'/api/v1/billing/review',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(raw)});
  assert.equal(r.status,503);assert.equal(called,0);
 }finally{await new Promise<void>((resolve,reject)=>server.close(e=>e?reject(e):resolve()));}
});

test('unmounted billing read candidate is unavailable on the existing application',async()=>{
 let calls=0;
 const server=createApp(undefined,async()=>{calls++;throw Error('unexpected upstream');});
 await new Promise<void>(resolve=>server.listen(0,'127.0.0.1',resolve));
 try{
  const a=server.address();assert.ok(a&&typeof a!=='string');
  const r=await fetch('http://127.0.0.1:'+a.port+'/api/v1/billing/review/read',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({kind:'discover',organizationId:id(1)})});
  assert.ok([404,503].includes(r.status));assert.equal(calls,0);
 }finally{await new Promise<void>((resolve,reject)=>server.close(e=>e?reject(e):resolve()));}
});
