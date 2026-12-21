import {annualPaymentFlow} from '../src/billing/annual-payment-flow.ts';
import test from 'node:test';
import assert from 'node:assert/strict';
import {allowedRpcPath} from '../src/http/rpc-policy.ts';
import {organizationMethods} from '../src/workers/organization-routes.ts';
import {createCheckoutCreation} from '../src/billing/checkout-creation.ts';
import {createPaymentReconciliation} from '../src/billing/payment-reconciliation.ts';
import {createPaymongoPaidEventVerifier} from '../src/billing/paymongo-paid-event.ts';
import {createHmac,randomUUID} from 'node:crypto';

const path='/api/v1/organizations/'+randomUUID()+'/annual-review';
test('only the public PHP catalog is anonymous',()=>{
 assert.deepEqual(organizationMethods('/api/v1/pricing/annual'),['GET']);
 assert.deepEqual(organizationMethods(path),['GET','POST']);
 for(const p of [path+'/',path+'?org=2',path+'/create','/api/v1/pricing/annual/'])assert.equal(organizationMethods(p),undefined);
 assert.ok(allowedRpcPath('/rest/v1/rpc/tw_c2_annual_prices',undefined));
 assert.equal(allowedRpcPath('/rest/v1/rpc/tw_c2_php_review',undefined),false);
 assert.ok(allowedRpcPath('/rest/v1/rpc/tw_c2_php_review','fixture'));
});
const invoiceId=randomUUID(),payerId=randomUUID(),claimId=randomUUID(),checkoutId='cs_fixture',merchantReference='fixture';
const amount=123456, now=1800000000000;
const claim={invoiceId,claimId,merchantReference,payableMinor:amount,currency:'PHP' as const};
const target={...claim,checkoutId,createdAt:now-10000};
const cfg={merchantReference,secretKey:['sk','live','synthetic_fixture_only'].join('_'),paymentMethods:['qrph'] as const};
const signal=new AbortController().signal;
const payment={type:'payment',id:'pay_fixture',attributes:{status:'paid',source:{type:'qrph'},amount,currency:'PHP',refunded:false,disputed:false,refunds:[],paid_at:now/1000-2}};
const session=(payments:unknown[]=[])=>({data:{type:'checkout_session',id:checkoutId,attributes:{
 livemode:true,status:'active',reference_number:'tw-'+invoiceId,checkout_url:'https://checkout.paymongo.com/fixture',
 payment_method_types:['qrph'],line_items:[{amount,currency:'PHP',quantity:1}],payments}}});
test('a reviewed price must match the retrieved session before handoff. Resume never posts a second time',async()=>{
 let created=0,finished=0;
 const provider:typeof fetch=async(url,init)=>{
  assert.equal(init?.redirect,'manual');
  if(init?.method==='POST'){
   created++;assert.equal(url,'https://api.paymongo.com/v2/checkout_sessions');
   const attrs=JSON.parse(String(init.body)).data.attributes;
   assert.deepEqual(attrs.payment_method_types,['qrph']);
   assert.equal(attrs.line_items[0].amount,amount);assert.equal(attrs.reference_number,'tw-'+invoiceId);assert.equal(attrs.pass_on_fees,false);
  }else assert.equal(url,'https://api.paymongo.com/v1/checkout_sessions/'+checkoutId);
  return Response.json(session());
 };
 const ports={claim:async()=>claim,observe:async()=>checkoutId,resume:async()=>target,finish:async()=>{finished++;return invoiceId;}};
 const checkout=createCheckoutCreation(cfg,ports,provider);
 assert.equal((await checkout.create(invoiceId,payerId,signal)).status,'checkout-created');
 assert.equal((await checkout.resume(invoiceId,payerId,signal)).checkoutUrl,'https://checkout.paymongo.com/fixture');
 assert.equal(created,1);assert.equal(finished,2);
 const wrong=session();wrong.data.attributes.line_items[0].amount++;
 await assert.rejects(createCheckoutCreation(cfg,ports,async()=>Response.json(wrong)).resume(invoiceId,payerId,signal));
 assert.equal(finished,2);
});
test('mismatched amounts, disputes, refunds or duplicate payments cannot settle',async()=>{
 let count=0;
 const read=(items:unknown[])=>createPaymentReconciliation(cfg,{target:async()=>target,settle:async()=>{count++;return invoiceId;}},async()=>Response.json(session(items)),()=>now)(invoiceId,payerId,signal);
 for(const changes of [{amount:1},{currency:'USD'},{source:{type:'card'}},{disputed:true},{refunded:true},{refunds:[{}]},{livemode:false}]){
  await assert.rejects(read([{...payment,attributes:{...payment.attributes,...changes}}]));
 }
 await assert.rejects(read([payment,payment]));
 assert.equal((await read([])).status,'payment-unconfirmed');assert.equal(count,0);
 assert.equal((await read([payment])).status,'fulfilled');assert.equal(count,1);
});
test('verify exact signed bytes, mode, timestamp, bound session and paid amount',()=>{
 const webhookSecret=randomUUID();
 const verify=createPaymongoPaidEventVerifier({webhookSecret,merchantReference,live:true,requireExplicitRefundDisputeEvidence:true},()=>now);
 const bytes=Buffer.from(JSON.stringify({data:{id:'evt_fixture',type:'event',attributes:{type:'checkout_session.payment.paid',livemode:true,data:session([payment]).data}}}));
 const header=(t:number)=>'t='+t+',te=,li='+createHmac('sha256',webhookSecret).update(t+'.').update(bytes).digest('hex');
 const signed=header(now/1000);
 assert.equal(verify(bytes,signed,target).paidMinor,amount);
 assert.throws(()=>verify(Buffer.concat([bytes,Buffer.from(' ')]),signed,target));
 assert.throws(()=>verify(bytes,header(now/1000-301),target));
 assert.throws(()=>verify(bytes,signed,{...target,checkoutId:'cs_different'}));
 assert.throws(()=>verify(bytes,signed,{...target,payableMinor:1}));
 assert.throws(()=>verify(bytes,signed.replace('te=,li=','li=,te='),target));
});

test('signed payment, server record and current provider response must all agree',async()=>{
 const webhookSecret=randomUUID(),org=randomUUID();
 const bytes=Buffer.from(JSON.stringify({data:{id:'evt_fixture',type:'event',attributes:{type:'checkout_session.payment.paid',livemode:true,data:session([payment]).data}}}));
 const header='t='+now/1000+',te=,li='+createHmac('sha256',webhookSecret).update(now/1000+'.').update(bytes).digest('hex');
 let calls=0,settlements=0,posts=0,mode='ok';
 const db=async(sql:string,args:readonly unknown[])=>{
  calls++;
  if(sql.includes('annual_checkout_step_v1')){
   assert.equal(args[1],org);assert.equal(args[2],payerId);assert.equal(args[3],3);assert.equal(args[4],1);
   if(args[0]==='claim')return {rows:[{value:{...claim,invoiceId:args[5]}}]};
   if(args[0]==='resume')return {rows:[{value:target}]};
   assert.equal(args[7],claimId);assert.equal(args[8],checkoutId);
   return {rows:[{value:args[0]==='observe'?checkoutId:args[5]}]};
  }
  if(sql.includes('settle_annual_checkout_v1')){
   assert.deepEqual(args,[invoiceId,merchantReference,payment.id,checkoutId,'evt_fixture',amount,'PHP',new Date(now-2000).toISOString()]);
   settlements++;return {rows:[{value:invoiceId}]};
  }
  assert.deepEqual(args,[invoiceId,merchantReference,checkoutId]);
  return {rows:mode==='unbound'?[]:[{value:{...target,ownerId:payerId}}]};
 };
 let ref='tw-'+invoiceId;
 const provider:typeof fetch=async(_url,init)=>{
  if(init?.method==='POST'){posts++;ref=JSON.parse(String(init.body)).data.attributes.reference_number;}
  const json=session(mode==='checkout'?[]:mode==='absent'?[]:[{...payment,id:mode==='other'?'pay_other':payment.id}]);
  json.data.attributes.reference_number=ref;
  return Response.json(json);
 };
 const flow=annualPaymentFlow({...cfg,webhookSecret},db,provider,()=>now);
 await assert.rejects(flow.confirm(bytes,'invalid',signal));
 assert.equal(calls,0);
 for(mode of ['unbound','other','absent'])await assert.rejects(flow.confirm(bytes,header,signal));
 assert.equal(settlements,0);
 mode='ok';
 assert.equal((await flow.confirm(bytes,header,signal)).status,'fulfilled');
 assert.equal(settlements,1);
 mode='checkout';
 const actor={organizationId:org,principalId:payerId},plan={version:1,revision:3};
 await flow.begin(actor,plan,signal,invoiceId);
 assert.equal(posts,0);
 await flow.begin(actor,plan,signal);
 assert.equal(posts,1);
});

async function rejectForeign(flow:ReturnType<typeof annualPaymentFlow>,secret:string,type:string,data:unknown){
 const bytes=Buffer.from(JSON.stringify({data:{id:'evt_other_app',type:'event',
  attributes:{type,livemode:true,data}}}));
 const timestamp=now/1000;
 const mac=createHmac('sha256',secret).update(timestamp+'.').update(bytes).digest('hex');
 await assert.rejects(flow.confirm(bytes,'t='+timestamp+',te=,li='+mac,signal),/ANNUAL_PAYMENT_UNCONFIRMED/);
}

test('other apps on the same merchant cannot unlock a TalaWorks organization',async()=>{
 const webhookSecret=randomUUID();
 let queries=0,network=0;
 const flow=annualPaymentFlow({...cfg,webhookSecret},async()=>{
  queries++;
  return {rows:[]};
 },async()=>{
  network++;
  throw Error('Unexpected provider call');
 },()=>now);
 // Even authenticated events for exactly the same amount must be scoped to this product.
 const otherPayment={...payment,attributes:{...payment.attributes,payment_intent_id:'pi_external',source:{type:'qrph'}}};
 await rejectForeign(flow,webhookSecret,'payment.paid',otherPayment);
 await rejectForeign(flow,webhookSecret,'payment_intent.succeeded',{type:'payment_intent',id:'pi_external',
  attributes:{status:'succeeded',amount,currency:'PHP',payments:[otherPayment]}});
 const checkout=session([payment]).data;
 for(const prefix of ['studyverse-','cpos-','']){
  await rejectForeign(flow,webhookSecret,'checkout_session.payment.paid',{...checkout,
   attributes:{...checkout.attributes,reference_number:prefix+invoiceId}});
 }
 await rejectForeign(flow,randomUUID(),'checkout_session.payment.paid',checkout);
 assert.equal(queries,0);
 assert.equal(network,0);
});

test('a matching reference and amount alone cannot authorize a different checkout',async()=>{
 const webhookSecret=randomUUID();
 let reads=0,writes=0,network=0;
 const flow=annualPaymentFlow({...cfg,webhookSecret},async(sql)=>{
  if(sql.includes('from tw_billing_private.annual_checkout_claims_v1'))reads++;
  else writes++;
  return {rows:[{value:{...target,ownerId:payerId}}]};
 },async()=>{network++;throw Error('Unexpected provider call');},()=>now);
 const other={...session([payment]).data,id:'cs_other_app'};
 await rejectForeign(flow,webhookSecret,'checkout_session.payment.paid',other);
 assert.deepEqual({reads,writes,network},{reads:1,writes:0,network:0});
});
