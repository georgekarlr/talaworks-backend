import test from 'node:test';
import assert from 'node:assert/strict';
import {assertInactiveBillingBundle} from '../scripts/check-inactive-billing-bundle.mjs';
const compatibility='src/workers/compatibility-entry.ts';
const canonical='src/workers/canonical-production-entry.ts';
function fixture(entry=compatibility,extra:string[]=[]){
 const paths=[entry,'src/http/app.ts',...extra];
 return {inputs:Object.fromEntries(paths.map(p=>[p,{bytes:100,imports:[]}])),outputs:{'review.mjs':{entryPoint:entry,inputs:Object.fromEntries(paths.map(p=>[p,{bytesInOutput:10}]))}}};
}
const denied=(value:unknown,entry=compatibility)=>assert.throws(()=>assertInactiveBillingBundle(value,entry),/INACTIVE_BILLING_BUNDLE_REVIEW_FAILED/);
test('accepts distinct correctly attributed compatibility and canonical metadata',()=>{
 assert.equal(assertInactiveBillingBundle(fixture(),compatibility),true);
 assert.equal(assertInactiveBillingBundle(fixture(canonical,[compatibility]),canonical),true);
});
test('rejects swapped, absent, multiple and unsupported entrypoints',()=>{
 denied(fixture(canonical));denied(fixture(),canonical);denied(fixture(),'src/unknown.ts');
 denied({inputs:{},outputs:{}});
 const meta=fixture();denied({...meta,outputs:{...meta.outputs,'extra.mjs':{entryPoint:canonical,inputs:{}}}});
 denied({...meta,outputs:{'review.mjs':{inputs:{}}}});
});
test('rejects malformed metadata and output attribution absent from input graph',()=>{
 for(const value of [null,[],{}, {inputs:[],outputs:{}},{inputs:{[compatibility]:{}},outputs:{'review.mjs':null}}])denied(value);
 const meta=fixture();denied({...meta,outputs:{'review.mjs':{entryPoint:compatibility,inputs:{'unknown.ts':{}}}}});
 denied({...meta,outputs:{'review.mjs':{entryPoint:compatibility,inputs:{[compatibility]:{},'unknown.ts':{}}}}});
});
test('rejects billing composition even if present only in input graph',()=>{
 for(const path of ['billing-canonical-candidate','billing-canonical-composition','billing-canonical-bindings','billing-canonical-boundary','billing-serving','billing-provider-serving','billing-release-policy']){
  const source='src/workers/'+path+'.ts';
  const meta=fixture();
  denied({...meta,inputs:{...meta.inputs,[source]:{bytes:10,imports:[]}}});
  denied(fixture(compatibility,[source]));
 }
});
test('normalizes absolute and Windows graph paths when checking excluded modules',()=>{
 for(const path of ['/checkout/src/workers/billing-canonical-candidate.ts','C:\\checkout\\src\\workers\\billing-provider-serving.ts'])denied(fixture(compatibility,[path]));
});
test('rejects direct imports of inactive payment code without a billing Worker wrapper',()=>{
 for(const entry of [compatibility,canonical]){
  for(const name of ['annual-payment-flow','payment-reconciliation','checkout-creation','paymongo-paid-event','payment-webhook-ingress']){
   const path='src/billing/'+name+'.ts';
   const meta=fixture(entry);
   denied({...meta,inputs:{...meta.inputs,[path]:{bytes:1,imports:[]}}},entry);
   denied(fixture(entry,[path]),entry);
  }
 }
});

test('isolates annual checkout, notification and reader code even without a provider import',()=>{
 for(const entry of [compatibility,canonical]){
  for(const path of ['src/http/annual-checkout.ts','src/workers/annual-compatibility-entry.ts',
   'src/workers/annual-owner-edge.ts','src/workers/paymongo-webhook.mjs',
   'src/workers/annual-checkout-reader.mjs','src/workers/private-annual-entry.mjs','src/billing/nested/provider.mjs']){
   denied(fixture(entry,[path]),entry);
   const meta=fixture(entry);
   denied({...meta,inputs:{...meta.inputs,[path]:{bytes:1,imports:[]}}},entry);
  }
 }
});
