import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHmac,randomUUID} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {DatabaseSync} from 'node:sqlite';
import {paymongoPath,receivePaymongo} from '../src/workers/paymongo-webhook.mjs';

const origin='https://talaworks-api.ceintelly.com';
function fixture(legacy=false){
  const db=new DatabaseSync(':memory:');
  db.exec(readFileSync(new URL('../docs/sql/paymongo-notifications.d1.sql',import.meta.url),'utf8'));
  if(legacy)db.exec("INSERT INTO paymongo_notifications(live,event_id,payment_id,kind,created_at) VALUES(1,'evt_1','pay_1','payment.paid',1700000000)");
  db.exec(readFileSync(new URL('../docs/sql/annual-notification-links.d1.sql',import.meta.url),'utf8'));
  const secret:string=randomUUID();
  const store={
    prepare:(sql:string)=>({bind:(...args:(string|number)[])=>()=>({success:true,results:db.prepare(sql).all(...args)})}),
    batch:async (commands:Array<()=>unknown>)=>commands.map(run=>run())
  };
  const env={TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
    PAYMONGO_WEBHOOK_SECRET:secret,PAYMONGO_NOTIFICATIONS:store};
  const rows=()=>db.prepare('SELECT * FROM paymongo_notifications').all();
  function event(live=false,status='paid',id='evt_1'){
    return {data:{id,type:'event',attributes:{type:'payment.'+status,livemode:live,created_at:1700000000,
      data:{id:'pay_1',type:'payment',attributes:{status,amount:10000,currency:'PHP',billing:{email:'private@example.test'}}}}}};
  }
  function signature(raw:string,live=false,time=Math.floor(Date.now()/1000)){
    const mac=createHmac('sha256',secret).update(time+'.'+raw).digest('hex');
    return 't='+time+',te='+(live?'':mac)+',li='+(live?mac:'');
  }
  async function post(body:string,sig=signature(body),extra:Record<string,string>={}){
    const req=new Request(origin+paymongoPath,{method:'POST',body,headers:{'content-type':'application/json; charset=utf-8','Paymongo-Signature':sig,...extra}});
    const r=await receivePaymongo(req,env);
    assert.equal(r.headers.get('cache-control'),'no-store');
    assert.equal(await r.text(),'');
    return r.status;
  }
  return {event,signature,post,env,rows};
}

test('paid and failed notifications are independent, minimal and idempotent in each mode',async()=>{
  const {event,post,signature,rows}=fixture();
  for(const live of [false,true])for(const status of ['paid','failed']){
    const raw=JSON.stringify(event(live,status,'evt_'+status),null,2);
    for(let i=0;i<2;i++)assert.equal(await post(raw,signature(raw,live)),204);
  }
  assert.equal(rows().length,4);
  assert.deepEqual(rows().map(row=>row.kind).sort(),['payment.failed','payment.failed','payment.paid','payment.paid']);
  assert.doesNotMatch(JSON.stringify(rows()),/private|10000|billing/);
});
test('a reused event id with conflicting payment details is never overwritten',async()=>{
  const {post,event,rows}=fixture();
  assert.equal(await post(JSON.stringify(event())),204);
  assert.equal(await post(JSON.stringify(event(false,'failed'))),409);
  assert.equal(rows()[0].kind,'payment.paid');
});
test('raw body, fresh timestamp, one valid signature, and matching mode are required',async()=>{
  const {post,signature,rows,event}=fixture();
  const body=JSON.stringify(event()),now=Math.floor(Date.now()/1000);
  for(const sig of ['',signature(body+' '),signature(body,false,now-310),signature(body,false,now+310),
    signature(body)+',te=abcd',signature(body).replace('li=','li='+'a'.repeat(64))]){
    assert.equal(await post(body,sig),401);
  }
  assert.equal(await post(body,signature(body,true)),422);
  assert.equal(rows().length,0);
});
test('only the requested events and payment status combinations are accepted',async()=>{
  const {post,rows,event}=fixture();
  const e=event();
  e.data.attributes.data.attributes.status='failed';
  assert.equal(await post(JSON.stringify(e)),422);
  assert.equal(await post(JSON.stringify(event(false,'refunded'))),422);
  assert.equal(await post('{'),400);
  assert.equal(await post('a'.repeat(262145)),413);
  assert.equal(await post('{}',undefined,{'content-encoding':'gzip'}),415);
  assert.deepEqual(rows(),[]);
});
test('route is POST-only and isolated from the browser and other hosts',async()=>{
  const {env}=fixture();
  for(const [url,status] of [[origin+paymongoPath,405],[origin+paymongoPath+'?test=1',404],['https://other.example.test'+paymongoPath,404]] as const){
    const response=await receivePaymongo(new Request(url),env);
    assert.equal(response.status,status);
    assert.equal(response.headers.has('access-control-allow-origin'),false);
  }
});
test('missing configuration or write failure never acknowledges an event',async()=>{
  const {post,event,env,rows}=fixture();
  const body=JSON.stringify(event());
  env.PAYMONGO_NOTIFICATIONS.batch=async()=>{throw Error('private database failure');};
  assert.equal(await post(body),503);
  assert.equal(rows().length,0);
  const unconfigured=fixture();
  unconfigured.env.PAYMONGO_WEBHOOK_SECRET='';
  assert.equal(await unconfigured.post(body),503);
  assert.equal(unconfigured.rows().length,0);
});

test('hosted checkout requires a TalaWorks reference and a single matching paid payment',async()=>{
  const {event,post,rows}=fixture();
  const paid=event().data.attributes.data;
  const failed={...event(false,'failed').data.attributes.data,id:'pay_2'};
  const send=(payments:unknown[],reference='tw-00000000-0000-4000-8000-000000000001')=>{
    const {data}=event();
    return post(JSON.stringify({data:{...data,attributes:{...data.attributes,type:'checkout_session.payment.paid',
      data:{type:'checkout_session',id:'cs_one',attributes:{reference_number:reference,payments}}}}}));
  };
  for(const list of [[],[failed],[paid,{...paid,id:'pay_other'}],[paid,paid],
    [{...paid,attributes:{...paid.attributes,currency:'USD'}}],[{...paid,attributes:{...paid.attributes,livemode:true}}]]){
    assert.equal(await send(list),422);
  }
  assert.equal(await send([paid],'tw-not-an-invoice'),422);
  assert.equal(rows().length,0);
  assert.equal(await send([failed,paid]),204);
  assert.equal(await send([failed,paid]),204);
  assert.equal(rows().length,1);
  assert.equal(rows()[0].kind,'payment.paid');
  assert.equal(rows()[0].payment_id,'pay_1');
  assert.doesNotMatch(JSON.stringify(rows()),/private|10000|billing|cs_one|tw-/);
});

test('signed checkouts outside TalaWorks are acknowledged without storage, including on retry',async()=>{
  const {event,env,post,signature,rows}=fixture();
  env.PAYMONGO_NOTIFICATIONS.batch=async()=>assert.fail('unrelated event reached storage');
  const {data}=event(true);
  for(const reference_number of ['foreign-order',null,undefined]){
    const body=JSON.stringify({data:{...data,attributes:{...data.attributes,type:'checkout_session.payment.paid',
      data:{type:'checkout_session',id:'cs_other',attributes:{reference_number,payments:[data.attributes.data]}}}}});
    assert.equal(await post(body,signature(body+' ',true)),401);
    assert.equal(await post(body,signature(body,false)),422);
    for(let i=0;i<2;i++)assert.equal(await post(body,signature(body,true)),204);
  }
  assert.equal(rows().length,0);
});

test('only live hosted deliveries carry a recoverable exact order link and retries cannot rewrite it',async()=>{
 const {event,post,signature,rows}=fixture();
 const invoice=randomUUID();
 async function send(live:boolean,checkout:string,amount:number,id:string){
  const {data}=event(live,'paid',id);
  const paid=data.attributes.data;
  const raw=JSON.stringify({data:{...data,attributes:{...data.attributes,type:'checkout_session.payment.paid',
   data:{type:'checkout_session',id:checkout,attributes:{livemode:live,reference_number:'tw-'+invoice,
    payment_method_types:['qrph'],payments:[{...paid,attributes:{...paid.attributes,amount,livemode:live,
     source:{type:'qrph'},paid_at:1700000000,disputed:false,refunds:[]}}]}}}}});
  return post(raw,signature(raw,live));
 }
 assert.equal(await send(false,'cs_other',10000,'evt_1'),204);
 assert.equal(await send(true,'cs_paid',10000,'evt_1'),204);
 assert.equal(await send(true,'cs_paid',10000,'evt_1'),204);
 assert.equal(await send(true,'cs_other',10000,'evt_1'),409);
 assert.equal(await send(true,'cs_paid',10100,'evt_1'),409);
 const live=rows().filter(row=>row.live===1);
 assert.equal(live.length,1);
 assert.equal(live[0].annual_invoice,invoice);
 assert.equal(live[0].annual_checkout,'cs_paid');
 assert.match(String(live[0].annual_match),/^[a-f0-9]{64}$/);
 assert.equal(rows().find(row=>row.live===0)?.annual_invoice,null);
 assert.doesNotMatch(JSON.stringify(rows()),/private@example|billing|amount|source/);
});

test('matching pre-upgrade delivery retries are acknowledged without reconstructing an old link',async()=>{
 const {event,post,signature,rows}=fixture(true);
 const {data}=event(true);
 const raw=JSON.stringify({data:{...data,attributes:{...data.attributes,type:'checkout_session.payment.paid',
  data:{type:'checkout_session',id:'cs_legacy',attributes:{reference_number:'tw-'+randomUUID(),payments:[data.attributes.data]}}}}});
 assert.equal(await post(raw,signature(raw,true)),204);
 assert.equal(rows().length,1);
 assert.equal(rows()[0].annual_invoice,null);
 const changed=raw.replace('pay_1','pay_changed');
 assert.equal(await post(changed,signature(changed,true)),409);
});
