// Isolated test environment only. Pipe the exact hosted webhook body on stdin.
// One authenticated GET, no checkout creation, production bindings or settlement.
import {createPaymongoPaidEventVerifier} from '../src/billing/paymongo-paid-event.ts';
import {isQrPhOnly,isQrPhSource,qrPhMinimumCentavos} from '../src/billing/qrph.ts';
import {machineJsonRequest} from '../src/storage/machine-json-response.ts';

function check(condition){
 if(!condition)throw Error('QRPH_TEST_UNCONFIRMED');
}

export async function verifySandbox(env,raw,http=fetch,clock=Date.now){
 const {PAYMONGO_SECRET_KEY_TEST:key,PAYMONGO_WEBHOOK_SECRET_TEST:webhookSecret,
  QRPH_TEST_INVOICE:invoiceId,QRPH_TEST_CHECKOUT:checkoutId,QRPH_TEST_SIGNATURE:signature}=env;
 const payableMinor=Number(env.QRPH_TEST_CENTAVOS),createdAt=Number(env.QRPH_TEST_STARTED_MS);
 check(typeof key==='string'&&/^sk_test_[A-Za-z0-9_-]{8,256}$/.test(key));
 check(typeof webhookSecret==='string'&&!/^(sk|pk)_(test|live)_/.test(webhookSecret));
 check(Number.isSafeInteger(payableMinor)&&payableMinor>=qrPhMinimumCentavos);
 // Accept only test-channel delivery as the receiver does. A second populated
 // signature slot is ambiguous, even when the test signature itself is valid.
 check(typeof signature==='string'&&signature.split(',').some(field=>field.trim()==='li='));
 const merchantReference='annual-qrph-sandbox';
 const verify=createPaymongoPaidEventVerifier({live:false,webhookSecret,merchantReference,
  requireExplicitRefundDisputeEvidence:true},clock);
 const event=verify(raw,signature,{merchantReference,invoiceId,checkoutId,payableMinor,currency:'PHP',createdAt});
 // The authenticated hosted envelope may omit method details. If provided,
 // they must agree with the independently fetched QR Ph checkout.
 const attrs=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(raw)).data.attributes;
 check(Number.isSafeInteger(attrs.created_at)&&attrs.created_at>0);
 const signed=attrs.data.attributes;
 check(signed.payment_method_types===undefined||isQrPhOnly(signed.payment_method_types));
 const paid=signed.payments.find(p=>p.id===event.paymentId).attributes;
 check(paid.source===undefined||isQrPhSource(paid.source));
 const session=await machineJsonRequest(http,'https://api.paymongo.com/v1/checkout_sessions/'+encodeURIComponent(event.checkoutId),
  {method:'GET',headers:{authorization:'Basic '+btoa(key+':'),accept:'application/json'}},131072,AbortSignal.timeout(15000));
 const data=session?.data,a=data?.attributes;
 check(data?.type==='checkout_session'&&data.id===checkoutId&&a?.livemode===false&&a.status==='active');
 check(a.reference_number==='tw-'+invoiceId&&isQrPhOnly(a.payment_method_types));
 check(a.pass_on_fees===undefined||a.pass_on_fees===false);
 check(Array.isArray(a.line_items)&&a.line_items.length===1);
 const [line]=a.line_items;
 check(line?.quantity===1&&line.amount===payableMinor&&line.currency==='PHP');
 check(Array.isArray(a.payments)&&a.payments.length<=100);
 const seen=new Set();
 let matched=false;
 for(const payment of a.payments){
  const p=payment?.attributes;
  check(payment?.type==='payment'&&/^pay_[A-Za-z0-9_-]{1,150}$/.test(payment.id)&&!seen.has(payment.id));
  seen.add(payment.id);
  check(p?.livemode===false);
  if(p.status==='failed')continue;
  check(p.status==='paid'&&payment.id===event.paymentId&&isQrPhSource(p.source));
  check(p.currency==='PHP'&&p.amount===payableMinor&&Number.isSafeInteger(p.paid_at)&&p.paid_at*1000===Date.parse(event.paidAt));
  check(p.disputed===false&&(p.refunded===undefined||p.refunded===false)&&Array.isArray(p.refunds)&&!p.refunds.length);
  matched=true;
 }
 check(matched);
 // Return only identifiers and checked values to the disposable rehearsal.
 // Never log the event body, provider response, credentials or customer data.
 return Object.freeze({mode:'test',...event});
}

if(import.meta.main){
 try{
  check(!process.stdin.isTTY&&process.env.PAYMONGO_SECRET_KEY_TEST);
  const chunks=[];
  let size=0;
  for await(const chunk of process.stdin){
   size+=chunk.length;
   check(size<=262144);
   chunks.push(chunk);
  }
  await verifySandbox(process.env,Buffer.concat(chunks));
  console.log('PASS signed test notification matches the QR Ph test checkout');
 }catch{
  console.error('QR Ph sandbox check incomplete. Verify isolated test settings, recent signed body and checkout details.');
  process.exitCode=1;
 }
}
