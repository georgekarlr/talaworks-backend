import test from 'node:test';
import assert from 'node:assert/strict';
import checkout from '../deployment/ceintelly/tala.mjs';
import {deliver} from '../deployment/ceintelly/activation.mjs';
import {observeTermOrder} from '../deployment/ceintelly/checkout-status.mjs';

const org=crypto.randomUUID(),actor=crypto.randomUUID(),id=crypto.randomUUID();
const organization={organizationId:org,ownerPrincipalId:actor,status:'active'};
const paid={id,state:'paid',receipt:'matched',activation:'acknowledged',delivered:1700000001,paid_at:1700000000};
const history=[{order_ref:id}];

test('a tracked order is private, exact and never confirmed from a partial history alone',async()=>{
 const observe=async(orders,entries=history)=>{
  const env={ORDERS:{operations:async input=>{
   assert.deepEqual(input,{op:'orders',scope:org,actor});
   return {orders};
  }}};
  return observeTermOrder(env,organization,id,entries);
 };
 const cancelled={id,state:'cancelled',paid_at:null,delivered:null};
 for(const [orders,entries,state] of [
  [[{...paid,items:['private']}],history,'acknowledged'],
  [[paid],[],'unverified'],
  [[paid,paid],history,'unverified'],
  [[{...paid,id:crypto.randomUUID()}],history,'unverified'],
  [[{...paid,activation:'pending'}],history,'pending'],
  [[{...paid,delivered:null}],history,'pending'],
  [[{...paid,delivered:'invalid'}],history,'pending'],
  [[{...paid,receipt:null}],history,'review'],
  [[{...paid,activation:'review'}],history,'review'],
  [[{id,state:'ready',expires:1}],[],'unverified'],
  [[cancelled],[],'cancelled'],
  [[cancelled],history,'review'],
  [[{...cancelled,paid_at:1700000000}],[],'review'],
  [null,history,'unverified']
 ])assert.deepEqual(await observe(orders,entries),{id,state});
});

test('owner status stays read-only across partial delivery and a successful retry',async t=>{
 const origin='https://talaworks.ceintelly.com';
 let allowed=false,complete=false,acknowledged=false,unavailable=false,current=null;
 const grants=new Set(),commands=[],observations=[];
 const payment={...paid,delivered:null,account_id:actor,organization_id:org,idempotency_key:'b'.repeat(64),
   purpose:'annual',payment:'pay_fixture',paidAt:paid.paid_at,ref:'b'.repeat(64),amount:30000,
   plan:{version:3,lines:[{key:'base'},{key:'seat'}]}};
 const env={TW_TOKEN:'fixture',SUPABASE_PUBLISHABLE_KEY:'fixture',API:{fetch:async request=>{
  assert.equal(request.url,'https://talaworks-api.ceintelly.com/api/v1/organizations/'+org);
  return Response.json({organization,permissions:{isActiveOwner:allowed}});
 }},ORDERS:{
  enabled:()=>true,status:()=>current,pending:()=>[payment],
  applied:async order=>{assert.equal(order,id);acknowledged=true},
  operations:async input=>{
   if(input.op==='retry')return;
   observations.push(input);
   if(unavailable)throw Error('unavailable');
   return {orders:[{...paid,delivered:acknowledged?paid.delivered:null,items:['private']}]};
  }
 }};
 t.mock.method(globalThis,'fetch',async (url,options)=>{
  assert.ok(url.endsWith('/rpc/tw_renewal_v2'));
  const {p}=JSON.parse(options.body);
  assert.equal(p.organization_id,org);assert.equal(p.account_id,actor);
  commands.push(p.action);
  if(p.action==='list')return Response.json({units:[],history:[...grants].map(key=>({order_ref:id,key}))});
  assert.equal(p.action,'settle');
  grants.add('base');
  if(complete)grants.add('seat');
  return Response.json({applied:complete?id:null,payment:p.payment});
 });
 const read=(orderId=id)=>checkout.fetch(new Request(origin+'/ceintelly-qrph',{
  method:'POST',headers:{origin,'cf-connecting-ip':'192.0.2.20','content-type':'application/json',authorization:'Bearer fixture'},
  body:JSON.stringify({action:'terms',org,orderId,account_id:crypto.randomUUID()})
 }),env);
 assert.equal((await read()).status,403);
 assert.equal((await read('invalid')).status,400);
 assert.deepEqual(commands,[]);assert.deepEqual(observations,[]);
 allowed=true;
 current={id,state:'paid',amount:30000,package:'{"version":3}'};
 assert.equal((await (await read()).json()).pending.resumable,false);
 assert.deepEqual(observations,[]);
 await deliver(env);
 assert.equal(acknowledged,false);
 current=null;
 const check=async state=>{
  const res=await read();assert.equal(res.status,200);
  assert.equal(res.headers.get('cache-control'),'no-store');
  const body=await res.json();
  assert.deepEqual(body.observation,{id,state});
  assert.ok(!JSON.stringify(body).includes('private'));
 };
 await check('pending');
 unavailable=true;await check('unverified');unavailable=false;
 complete=true;await deliver(env);await check('acknowledged');
 assert.equal(grants.size,2);
 assert.deepEqual(commands,['list','settle','list','list','settle','list']);
 assert.deepEqual(observations,Array(3).fill({op:'orders',scope:org,actor}));
});
