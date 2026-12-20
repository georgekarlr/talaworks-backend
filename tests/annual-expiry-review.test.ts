import assert from 'node:assert/strict';
import test from 'node:test';
import {randomUUID} from 'node:crypto';
import {reviewExpiredAnnualCheckout} from '../src/billing/annual-expiry-review.ts';

const settings={PAYMONGO_SECRET_KEY:'sk_live_'+'offline_fixture',TALAWORKS_ANNUAL_PROOF_KEY:'ab'.repeat(32)};
const target={invoiceId:randomUUID(),checkoutId:'cs_offline',payableMinor:20000,createdAt:1800000000000};
const decision={outcome:'confirmed-unpaid' as const,caseId:randomUUID()};
const now=()=>target.createdAt+120000;
const base={amount:target.payableMinor,currency:'PHP',livemode:true};
const failed={id:'pay_old',type:'payment',attributes:{...base,status:'failed',source:{type:'qrph'},disputed:false,refunds:[]}};
const intent={type:'payment_intent',attributes:{...base,status:'cancelled',payments:[failed]}};
const session={status:'expired',livemode:true,reference_number:'tw-'+target.invoiceId,payment_method_types:['qrph'],
 line_items:[{amount:target.payableMinor,quantity:1,currency:'PHP'}],payments:[failed],payment_intent:intent};

function review(changes:Record<string,unknown>={}){
 return reviewExpiredAnnualCheckout(settings,target,decision,async(url,init)=>{
  assert.equal(url,'https://api.paymongo.com/v1/checkout_sessions/'+target.checkoutId);
  assert.equal(init?.method,'GET');
  assert.equal(init?.redirect,'manual');
  return Response.json({data:{id:target.checkoutId,type:'checkout_session',attributes:{...session,...changes}}});
 },now);
}

test('review requires a terminal hosted session, exact order and cancelled intent when present',async()=>{
 const proof=await review();
 assert.deepEqual(JSON.parse(proof.envelope),{type:'talaworks.annual.expired-unpaid.v1',merchant:'talaworks-annual-v1',
  caseId:decision.caseId,invoice:target.invoiceId,checkout:target.checkoutId,amount:target.payableMinor,
  currency:'PHP',started:target.createdAt,issued:now()/1000});
 assert.match(proof.mac,/^[0-9a-f]{64}$/);
 for(const patch of [{status:'active'},{livemode:false},{payments:undefined},{reference_number:'tw-'+randomUUID()},
  {payment_method_types:['qrph','card']},{line_items:[]},{pass_on_fees:true},
  {payments:[failed,failed]},{payments:[]},{payment_intent:{...intent,attributes:{...intent.attributes,status:'processing'}}},
  {payment_intent:{...intent,attributes:{...intent.attributes,payments:[{...failed,id:'pay_other'}]}}}]){
  await assert.rejects(review(patch));
 }
});

test('late, ambiguous or contradictory attempts cannot produce an unpaid proof',async()=>{
 for(const patch of [{status:'processing'},{status:'paid',paid_at:now()/1000},{paid_at:now()/1000},
  {source:{type:'card'}},{amount:1},{currency:'USD'},{livemode:false},{refunded:true},{disputed:true},{refunds:[{}]}]){
  const payment={...failed,attributes:{...failed.attributes,...patch}};
  await assert.rejects(review({payments:[payment],payment_intent:null}));
  await assert.rejects(review({payment_intent:{...intent,attributes:{...intent.attributes,payments:[payment]}}}));
 }
});

test('no account lookup for missing checkout identity, unsupported review or invalid credentials',async()=>{
 let calls=0;
 const http=async():Promise<never>=>{calls++;throw Error('Unexpected request');};
 for(const input of [{...target,checkoutId:''},{...target,createdAt:now()+1}])
  await assert.rejects(reviewExpiredAnnualCheckout(settings,input,decision,http,now));
 await assert.rejects(reviewExpiredAnnualCheckout(settings,target,{...decision,caseId:''},http,now));
 await assert.rejects(reviewExpiredAnnualCheckout({...settings,PAYMONGO_SECRET_KEY:'sk_test_'+'fixture_key'},target,decision,http,now));
 assert.equal(calls,0);
});
