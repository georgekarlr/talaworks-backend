import test from 'node:test';
import assert from 'node:assert/strict';
import {createHmac} from 'node:crypto';
import {verifySandbox} from '../scripts/check-annual-qrph-sandbox.mjs';

const now=1800000000,invoice='11111111-1111-4111-8111-111111111111';
const key='sk_test_'+'offline_fixture',secret='offline-notification-fixture';
const payment={id:'pay_example',type:'payment',attributes:{livemode:false,status:'paid',paid_at:now-1,
 amount:15000,currency:'PHP',source:{type:'qrph'},disputed:false,refunds:[]}};
const checkout={id:'cs_example',type:'checkout_session',attributes:{livemode:false,status:'active',
 reference_number:'tw-'+invoice,payment_method_types:['qrph'],payments:[payment],
 line_items:[{quantity:1,currency:'PHP',amount:15000}]}};
const body=Buffer.from(JSON.stringify({data:{id:'evt_example',type:'event',
 attributes:{type:'checkout_session.payment.paid',created_at:now,livemode:false,data:checkout}}}));
const mac=createHmac('sha256',secret).update(now+'.').update(body).digest('hex');
const settings={PAYMONGO_SECRET_KEY_TEST:key,PAYMONGO_WEBHOOK_SECRET_TEST:secret,
 QRPH_TEST_INVOICE:invoice,QRPH_TEST_CHECKOUT:checkout.id,QRPH_TEST_SIGNATURE:'t='+now+',te='+mac+',li=',
 QRPH_TEST_CENTAVOS:'15000',QRPH_TEST_STARTED_MS:String((now-5)*1000)};
const clock=()=>now*1000;

test('the sandbox check reads only the matched test checkout once',async()=>{
 const calls:unknown[]=[];
 const result=await verifySandbox(settings,body,async(url,init={})=>{
  calls.push([url,init.method,init.redirect]);
  return Response.json({data:checkout});
 },clock);
 assert.deepEqual(calls,[['https://api.paymongo.com/v1/checkout_sessions/cs_example','GET','manual']]);
 assert.deepEqual(result,{mode:'test',merchantReference:'annual-qrph-sandbox',invoiceId:invoice,
  checkoutId:checkout.id,paymentId:payment.id,eventId:'evt_example',paidMinor:15000,currency:'PHP',
  paidAt:new Date((now-1)*1000).toISOString()});
 assert.ok(Object.isFrozen(result));
});

test('live or missing keys, invalid signatures and mismatched orders stop before provider I/O',async()=>{
 let requests=0;
 for(const patch of [{PAYMONGO_SECRET_KEY_TEST:'sk_live_'+'offline_fixture'},{PAYMONGO_SECRET_KEY_TEST:undefined},
  {QRPH_TEST_SIGNATURE:settings.QRPH_TEST_SIGNATURE+mac},
  {QRPH_TEST_SIGNATURE:'t='+now+',te=,li='+mac},{QRPH_TEST_CHECKOUT:'cs_other'},{QRPH_TEST_CENTAVOS:'14999'}]){
  await assert.rejects(verifySandbox({...settings,...patch},body,async()=>{requests++;throw Error("unexpected request");},clock));
 }
 assert.equal(requests,0);
});

test('sandbox rejects live, ambiguous, non-QR Ph or inconsistent readback',async()=>{
 const changed=(patch:Record<string,unknown>)=>({payments:[{...payment,attributes:{...payment.attributes,...patch}}]});
 for(const patch of [{livemode:true},{status:'expired'},{payments:[]},{payments:[payment,payment]},
  {payment_method_types:['qrph','card']},changed({source:{type:'card'}}),changed({livemode:true}),
  changed({paid_at:now}),changed({refunds:[{}]}),changed({amount:1}),changed({status:'pending'})]){
  await assert.rejects(verifySandbox(settings,body,async()=>Response.json({
   data:{...checkout,attributes:{...checkout.attributes,...patch}}}),clock));
 }
});

test('contradictions on a signed test notification prevent a checkout lookup',async()=>{
 let calls=0;
 for(const patch of [{payment_method_types:['qrph','card']},{payments:[{...payment,
  attributes:{...payment.attributes,source:{type:'card'}}}]}]){
  const message=JSON.parse(body.toString());
  Object.assign(message.data.attributes.data.attributes,patch);
  const raw=Buffer.from(JSON.stringify(message));
  const digest=createHmac('sha256',secret).update(now+'.').update(raw).digest('hex');
  const env={...settings,QRPH_TEST_SIGNATURE:'t='+now+',te='+digest+',li='};
  await assert.rejects(verifySandbox(env,raw,async()=>{calls++;throw Error('unexpected request');},clock));
 }
 assert.equal(calls,0);
});
