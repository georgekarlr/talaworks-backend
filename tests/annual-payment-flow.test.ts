// No network, merchant account, database or real credentials.
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHmac} from 'node:crypto';
import {annualPaymentFlow} from '../src/billing/annual-payment-flow.ts';

const invoice='12345678-1234-4012-8111-123456789012';
const owner='22222222-2222-4222-8222-222222222222';
const org='33333333-3333-4333-8333-333333333333';
const claim='44444444-4444-4444-8444-444444444444';
const now=1800000000000, seconds=now/1000, amount=186180;
const merchant='fixture', hook='synthetic-hook-for-offline-tests';
const settings=()=>({merchantReference:merchant,secretKey:'sk_live_'+'synthetic_fixture',
 webhookSecret:hook,paymentMethods:['qrph'] as ('qrph'|'card'|'gcash')[]});
const failure={message:'ANNUAL_PAYMENT_UNCONFIRMED'};
const expected={invoiceId:invoice,ownerId:owner,merchantReference:merchant,checkoutId:'cs_one',
 currency:'PHP',payableMinor:amount,createdAt:now-5000};
const item={amount,currency:'PHP',quantity:1};
function payment(status='paid',id='pay_one',changes={}){
 return {id,type:'payment',attributes:{source:{type:'qrph'},status,amount,currency:'PHP',livemode:true,
  paid_at:seconds-1,disputed:false,refunds:[],...changes}};
}
function session(changes={}){
 return {id:'cs_one',type:'checkout_session',attributes:{
  reference_number:'tw-'+invoice,status:'active',livemode:true,payment_method_types:['qrph'],payments:[payment()],
  line_items:[item],checkout_url:'https://checkout.paymongo.com/fixture',...changes}};
}
function notice(changes={},time=seconds){
 const raw=new TextEncoder().encode(JSON.stringify({data:{id:'evt_one',type:'event',attributes:{
  livemode:true,type:'checkout_session.payment.paid',data:session(changes)}}}));
 const signature=createHmac('sha256',hook).update(String(time)+'.').update(raw).digest('hex');
 return {raw,header:'t='+time+',te=,li='+signature};
}
const result=(value:unknown)=>({rows:[{value}]});
function fixture(options:{row?:unknown,readback?:object,receipt?:string,abortRead?:boolean}={}){
 const trace:string[]=[],writes:unknown[][]=[],controller=new AbortController();
 const config=settings();
 const flow=annualPaymentFlow(config,async (sql,args)=>{
  if(sql.includes('annual_checkout_claims_v1')){
   trace.push('lookup');
   assert.deepEqual(args,[invoice,merchant,'cs_one']);
   return result(options.row??expected);
  }
  if(!sql.includes('settle_annual_checkout_v1'))throw Error('Unexpected query');
  trace.push('settle');writes.push([...args]);
  return result(options.receipt??invoice);
 },async (_url,init)=>{
  trace.push('read');
  assert.equal(init?.method,'GET');
  assert.equal(init?.redirect,'manual');
  assert.equal(new Headers(init?.headers).get('authorization'),'Basic '+btoa(settings().secretKey+':'));
  if(options.abortRead)controller.abort();
  return Response.json({data:session(options.readback)});
 },()=>now);
 const confirm=({raw,header}=notice())=>flow.confirm(raw,header,controller.signal);
 return {trace,writes,config,confirm};
}

test('invalid or reused configuration fails before I/O without leaking input',()=>{
 let calls=0;
 const unexpected=async():Promise<never>=>{calls++;throw Error('Unexpected call');};
 for(const patch of [
  {webhookSecret:settings().secretKey},{webhookSecret:'too-short'},{webhookSecret:'sk_test_synthetic_key'},
  {merchantReference:hook},{merchantReference:settings().secretKey},{secretKey:'invalid'},
  {paymentMethods:[]},{paymentMethods:['card']},{paymentMethods:['qrph','gcash']},{paymentMethods:['qrph','qrph']},{paymentMethods:Array(1)}
 ]){
  assert.throws(()=>annualPaymentFlow({...settings(),...patch} as ReturnType<typeof settings>,unexpected,unexpected),failure);
 }
 assert.equal(calls,0);
});

test('checkout uses the original validated settings and binds only after observation and readback',async()=>{
 const config=settings(),trace:string[]=[];
 let id:unknown;
 const flow=annualPaymentFlow(config,async(_sql,args)=>{
  const [action,o,p,rev,v,inv,m,c,cs]=args;
  trace.push(String(action));
  assert.deepEqual([o,p,rev,v,m],[org,owner,2,1,merchant]);
  if(action==='claim'){
   id=inv;
   return result({...expected,invoiceId:inv,claimId:claim});
  }
  assert.deepEqual([inv,c,cs],[id,claim,'cs_one']);
  return result(action==='observe'?cs:id);
 },async(_url,init)=>{
  trace.push(String(init?.method));
  if(init?.method==='POST')assert.deepEqual(JSON.parse(String(init.body)).data.attributes.payment_method_types,['qrph']);
  return Response.json({data:session({payments:[],reference_number:'tw-'+id})});
 });
 config.paymentMethods[0]='gcash';config.merchantReference='changed';config.secretKey='changed';
 const output=await flow.begin({organizationId:org,principalId:owner},{version:1,revision:2},new AbortController().signal);
 assert.deepEqual(trace,['claim','POST','observe','GET','finish']);
 assert.deepEqual(output,{invoiceId:id,status:'checkout-created',checkoutUrl:'https://checkout.paymongo.com/fixture'});
});

test('only matching signed notice, stored claim and independent readback reach settlement',async()=>{
 const f=fixture();
 f.config.webhookSecret='changed';f.config.secretKey='changed';f.config.merchantReference='changed';
 assert.deepEqual(await f.confirm(notice({payments:[payment('failed','pay_previous'),payment()]})),
  {invoiceId:invoice,status:'fulfilled'});
 assert.deepEqual(f.trace,['lookup','read','settle']);
 assert.deepEqual(f.writes,[[invoice,merchant,'pay_one','cs_one','evt_one',amount,'PHP',new Date(now-1000).toISOString()]]);
});

test('stale, modified or ambiguous notices never touch a claim',async()=>{
 const modified=notice();modified.raw[0]^=1;
 const cases=[modified,notice({},seconds-301),notice({status:'expired'}),notice({pass_on_fees:true}),
  notice({line_items:[]}),notice({line_items:[{...item,amount:amount+1}]}),notice({line_items:[item,item]}),
  notice({payments:[payment(),payment('failed')]}),notice({payments:[payment(),payment('pending','pay_two')]}),
  notice({payments:[payment(),payment('paid','pay_two')]}),notice({payments:[payment('paid','pay_one',{refunded:'false'})]}),
  notice({payments:[payment(),payment('failed','pay_two',{livemode:false})]})];
 for(const n of cases){
  const f=fixture();
  await assert.rejects(f.confirm(n),failure);
  assert.deepEqual(f.trace,[]);
 }
});

test('claim mismatches fail before a provider request',async()=>{
 for(const change of [{payableMinor:amount+1},{createdAt:now},{merchantReference:'other'},
  {checkoutId:'cs_other'},{invoiceId:org},{currency:'USD'}]){
  const f=fixture({row:{...expected,...change}});
  await assert.rejects(f.confirm(),failure);
  assert.deepEqual(f.trace,['lookup']);
 }
});

test('inconsistent readback or cancellation cannot settle',async()=>{
 for(const readback of [{payment_method_types:undefined},{payment_method_types:['qrph','card']},
  {payments:[payment('paid','pay_one',{source:{type:'card'}})]},{payments:[payment('paid','pay_one',{source:undefined})]},
  {payments:[]},{payments:[payment('paid','pay_other')]},
  {payments:[payment('paid','pay_one',{paid_at:seconds-2})]},
  {payments:[payment('paid','pay_one',{refunded:1})]},
  {payments:[payment('paid','pay_one',{refunds:[{}]})]},
  {payments:[payment('paid','pay_one',{disputed:true})]},{line_items:[{...item,amount:amount+1}]}]){
  const f=fixture({readback});
  await assert.rejects(f.confirm(),failure);
  assert.deepEqual(f.trace,['lookup','read']);
 }
 const f=fixture({abortRead:true});
 await assert.rejects(f.confirm(),failure);
 assert.deepEqual(f.writes,[]);
});

test('an unexpected settlement acknowledgement cannot report activation or trigger an automatic retry',async()=>{
 const f=fixture({receipt:org});
 await assert.rejects(f.confirm(),failure);
 assert.deepEqual(f.trace,['lookup','read','settle']);
});

test('a lost provider response never retries the creation request',async()=>{
 const trace:string[]=[];
 const flow=annualPaymentFlow(settings(),async(_sql,args)=>{
  trace.push(String(args[0]));
  return result({...expected,invoiceId:args[5],claimId:claim});
 },async(_url,init)=>{
  trace.push(String(init?.method));
  throw Error('private transport detail');
 });
 await assert.rejects(flow.begin({organizationId:org,principalId:owner},{version:1,revision:2},
  new AbortController().signal),failure);
 assert.deepEqual(trace,['claim','POST']);
});

test('a missing or changed QR Ph method blocks reopening the saved checkout',async()=>{
 for(const payment_method_types of [undefined,[],['card'],['qrph','gcash']]){
  const trace:string[]=[];
  const flow=annualPaymentFlow(settings(),async(_sql,args)=>{
   trace.push(String(args[0]));
   return result({...expected,claimId:claim});
  },async(_url,init)=>{
   trace.push(String(init?.method));
   return Response.json({data:session({payments:[],payment_method_types})});
  });
  await assert.rejects(flow.begin({organizationId:org,principalId:owner},{version:1,revision:2},
   new AbortController().signal,invoice),failure);
  assert.deepEqual(trace,['resume','GET']);
 }
});

test('resuming an existing claim cannot issue another creation request',async()=>{
 const trace:string[]=[];
 const flow=annualPaymentFlow(settings(),async(_sql,args)=>{
  trace.push(String(args[0]));
  return result(args[0]==='resume'?{...expected,claimId:claim}:invoice);
 },async(_url,init)=>{
  trace.push(String(init?.method));
  return Response.json({data:session({payments:[]})});
 });
 const output=await flow.begin({organizationId:org,principalId:owner},{version:1,revision:2},
  new AbortController().signal,invoice);
 assert.equal(output.invoiceId,invoice);
 assert.deepEqual(trace,['resume','GET','finish']);
});
