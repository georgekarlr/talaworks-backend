// Local rehearsal only. No account, endpoint, listener, checkout URL or real key.
// The only databases are a fresh in-memory Postgres instance and SQLite inbox.
import assert from 'node:assert/strict';
import {createHmac,randomBytes,randomUUID} from 'node:crypto';
import {annualTestStore} from './annual-checkout-fixture.mjs';
import {verifySandbox} from './check-annual-qrph-sandbox.mjs';
import {receivePaymongo,paymongoPath} from '../tests/fixtures/paymongo-webhook.mjs';
import {paidEvent,AwaitingNotification} from '../src/billing/annual-checkout-service.ts';
import {stepSql,settleSql} from '../src/billing/annual-payment-flow.ts';

const merchant='annual-qrph-sandbox';
const secret=randomBytes(32).toString('hex');
const invoice=randomUUID(),checkout='cs_'+randomUUID();
const payment='pay_'+randomUUID(),event='evt_'+randomUUID();

async function reserve({value,org,user}){
 const review=await value('select public.tw_c2_php_review($1,0,2,1,1,1) as value',[org]);
 const step=(action,claim=null,id=null)=>value(stepSql,
  [action,org,user,review.revision,review.version,invoice,merchant,claim,id]);
 const claim=await step('claim');
 assert.equal(claim.payableMinor,review.annualMinor);
 assert.equal(await step('observe',claim.claimId,checkout),checkout);
 assert.equal(await step('finish',claim.claimId,checkout),invoice);
 const status=await value('select public.tw_c2_annual_payment_status($1) as value',[org]);
 assert.equal(status.pending.state,'pending');
 assert.equal(status.pending.amount,claim.payableMinor);
 return {amount:claim.payableMinor,started:Math.floor(Date.parse(status.pending.started)/1000)*1000};
}

function syntheticDelivery({amount,started}){
 const now=Math.floor(Date.now()/1000);
 const paid={type:'payment',id:payment,attributes:{livemode:false,status:'paid',source:{type:'qrph'},
  paid_at:now,amount,currency:'PHP',disputed:false,refunds:[]}};
 const failed={type:'payment',id:'pay_failed',attributes:{livemode:false,status:'failed'}};
 const session={id:checkout,type:'checkout_session',attributes:{livemode:false,status:'active',
  reference_number:'tw-'+invoice,payment_method_types:['qrph'],payments:[failed,paid],
  line_items:[{amount,currency:'PHP',quantity:1}]}};
 const raw=Buffer.from(JSON.stringify({data:{id:event,type:'event',attributes:{
  livemode:false,type:'checkout_session.payment.paid',created_at:now,data:session}}}));
 const mac=createHmac('sha256',secret).update(now+'.').update(raw).digest('hex');
 const signature='t='+now+',te='+mac+',li=';
 const settings={PAYMONGO_SECRET_KEY_TEST:'sk_test_'+'offline_fixture',PAYMONGO_WEBHOOK_SECRET_TEST:secret,
  QRPH_TEST_INVOICE:invoice,QRPH_TEST_CHECKOUT:checkout,QRPH_TEST_SIGNATURE:signature,
  QRPH_TEST_CENTAVOS:String(amount),QRPH_TEST_STARTED_MS:String(started)};
 const deliver=(inbox,body=raw)=>receivePaymongo(new Request('https://talaworks-api.ceintelly.com'+paymongoPath,{
  method:'POST',headers:{'content-type':'application/json','paymongo-signature':signature},body
 }),{TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
  PAYMONGO_NOTIFICATIONS:inbox,PAYMONGO_WEBHOOK_SECRET:secret});
 const read=patch=>verifySandbox(settings,raw,async(url,init)=>{
  assert.equal(init.method,'GET');
  assert.equal(url,'https://api.paymongo.com/v1/checkout_sessions/'+checkout);
  return Response.json({data:{...session,attributes:{...session.attributes,...patch}}});
 });
 return {raw,deliver,read};
}

async function rehearse({org,value,inbox},delivery){
 const status=()=>value('select public.tw_c2_annual_payment_status($1) as value',[org]);
 const access=()=>value('select (select to_jsonb(t) from tw_billing_private.annual_term_v1($1) t) as value',[org]);
 const notices=async()=> (await inbox.prepare(
  'select live,event_id,payment_id,kind from paymongo_notifications where event_id=?').bind(event).all()).results;
 const before=await status();
 assert.deepEqual(before.receipts,[]);
 assert.equal(await access(),null);
 assert.equal((await delivery.deliver(inbox,Buffer.concat([delivery.raw,Buffer.from(' ')]))).status,401);
 assert.equal((await notices()).length,0);

 // A lookup alone cannot activate. The live reader never accepts test rows.
 async function activate(patch={}){
  const e=await delivery.read(patch);
  assert.equal(e.mode,'test');
  assert.equal(e.merchantReference,merchant);
  const rows=await notices();
  if(rows.length!==1)throw Error('AWAITING_TEST_DELIVERY');
  assert.deepEqual({...rows[0]},{live:0,event_id:e.eventId,payment_id:e.paymentId,kind:'payment.paid'});
  // Only this disposable store receives the synthetic proof. The live
  // reconciliation and payment notification filters are never overridden.
  return value(settleSql,[e.invoiceId,e.merchantReference,e.paymentId,e.checkoutId,
   e.eventId,e.paidMinor,e.currency,e.paidAt]);
 }
 await assert.rejects(activate(),/AWAITING_TEST_DELIVERY/);
 assert.equal((await delivery.deliver(inbox)).status,204);
 await assert.rejects(paidEvent(inbox,payment),AwaitingNotification);
 await assert.rejects(activate({payment_method_types:['qrph','card']}),/QRPH_TEST_UNCONFIRMED/);
 await assert.rejects(activate({line_items:[{amount:before.pending.amount+1,currency:'PHP',quantity:1}]}),/QRPH_TEST_UNCONFIRMED/);
 assert.deepEqual(await status(),before);
 assert.equal(await access(),null);
 assert.equal(await activate(),invoice);
 const settled=await status(),term=await access();
 assert.equal(settled.pending,null);
 assert.equal(settled.receipts.length,1);
 const [receipt]=settled.receipts;
 assert.equal(receipt.invoiceId,invoice);
 assert.equal(receipt.amount,before.pending.amount);
 assert.equal(Date.parse(receipt.startsAt),Date.parse(receipt.paidAt));
 assert.equal(Date.parse(receipt.endsAt),Date.parse(term.ends_at));
 assert.equal(term.staff_seats,2);
 assert.equal(term.database_bytes,2000000000);
 assert.equal(term.file_bytes,1001000000000);
 const coverage=await value(`select jsonb_build_object(
  'annual',period_end=((period_start at time zone 'UTC')+interval '12 months') at time zone 'UTC',
  'beforeEnd',exists(select 1 from tw_billing_private.annual_coverage_v2(org_id,period_end-interval '1 microsecond')),
  'atEnd',exists(select 1 from tw_billing_private.annual_coverage_v2(org_id,period_end))) as value
  from tw_billing_private.organization_invoices where invoice_id=$1`,[invoice]);
 assert.deepEqual(coverage,{annual:true,beforeEnd:true,atEnd:false});
 assert.equal((await delivery.deliver(inbox)).status,204);
 assert.equal(await activate(),invoice);
 assert.deepEqual(await status(),settled);
 assert.deepEqual(await access(),term);
 await assert.rejects(paidEvent(inbox,payment),AwaitingNotification);
}

const store=await annualTestStore();
try{
 const plan=await reserve(store);
 await rehearse(store,syntheticDelivery(plan));
 console.log('PASS local QR Ph simulation, test-only delivery, delayed verification, one receipt, exact capacity, 12 months and replay');
}finally{await store.close();}
