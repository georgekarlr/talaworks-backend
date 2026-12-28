import {test} from 'node:test';
import assert from 'node:assert/strict';
import {checkoutLink,withActivation} from '../deployment/ceintelly/checkout-status.mjs';
import {organizationCart} from '../deployment/ceintelly/cart.mjs';
import {billingTeam} from '../deployment/ceintelly/team.mjs';
import {renewal} from '../deployment/ceintelly/renewal.mjs';

const org=crypto.randomUUID(),owner=crypto.randomUUID(),actor=crypto.randomUUID(),id=crypto.randomUUID();
const order={state:'ready',id,expires:Math.floor(Date.now()/1000)+600,ref:'bound',intent:'private',ticket:crypto.randomUUID()+crypto.randomUUID()};
const publicLink={id,ticket:order.ticket};
const organization={organizationId:org,ownerPrincipalId:owner,displayName:'Test'};
const tax={revision:1,cash:100};
const profile={kind:'individual',revision:1,buyer:'Buyer',email:'test@example.com',tin:'',branch:'',address:''};
const env={BILLING_PROFILES:'yes',SUPABASE_PUBLISHABLE_KEY:'fixture',TW_TOKEN:'fixture',
  ORDERS:{buyerQuote:()=>tax,enabled:()=>true,status:()=>order,cartPrice:(_,items)=>items?{lines:items,totalMinor:100}:{days:7},
    openCart:()=>order,resumeTerm:()=>({ticket:order.ticket,retained:true}),
    teamRecords:()=>({current:true,days:7})}};
const session=()=>({principal:{principalId:actor,accountState:'active'},session:{principalId:actor}});
function mockReads(t){
  t.mock.method(globalThis,'fetch',async (url,options)=>{
    const {p}=JSON.parse(options.body);
    if(url.endsWith('tw_ceintelly_billing_v1'))return Response.json({profile});
    if(p.action==='cartPreview')return Response.json({spans:p.plan.map(()=>({through:null}))});
    if(p.action==='cart')return Response.json({entries:[{sku:'TW_STAFF'},{sku:'TW_STORAGE'}],revision:0});
    if(p.data?.op==='context')return Response.json({owner,version:7,admin:false,rights:['pricing','details','qr'],refs:[]});
    if(['reserve','inspect','resume'].includes(p.data?.op))return Response.json({snapshot:{ref:order.ref,price:{totalMinor:100},tax,buyer:profile,days:7}});
    throw Error('Unexpected RPC');
  });
}
test('only ready, live orders return the handoff without provider fields',()=>{
  assert.deepEqual(checkoutLink(order),publicLink);
  for(const patch of [{state:'paid'},{state:'review'},{ticket:''},{id:null},{expires:0},{expires:undefined}])
    assert.throws(()=>checkoutLink({...order,...patch}));
});
test('single purchases, individual extensions and a mixed cart carry the authoritative order ID',async t=>{
  mockReads(t);
  for(const sku of ['TW_ANNUAL','TW_DATABASE','TW_STORAGE','TW_STAFF',null]){
    for(const target of [null,crypto.randomUUID()]){
      const data={op:'pay',attempt:crypto.randomUUID(),sku,target,years:1,instant:!!sku,revision:0,billingRevision:1,until:order.expires,ref:'bound'};
      assert.deepEqual(await organizationCart(env,organization,'scope',data,null,()=>order.ref),publicLink);
      await assert.rejects(organizationCart(env,organization,'scope',data,order,()=>order.ref));
    }
  }
});
test('resume requires the exact current order and billing revision',async t=>{
  mockReads(t);
  const input={action:'resumeTerm',orderId:id,billingRevision:1};
  const resume=(o,v=input)=>renewal(env,organization,'scope',v,o);
  assert.deepEqual(await resume(order),{...publicLink,retained:true});
  for(const patch of [{id:'other'},{state:'paid'},{expires:1}])assert.equal((await resume({...order,...patch})).state,'conflict');
  assert.equal((await resume(order,{...input,billingRevision:2})).state,'conflict');
});
test('delegated issue and resume are request and session bound',async t=>{
  mockReads(t);
  const run=(op,current,expected=actor)=>billingTeam({...env,ORDERS:{...env.ORDERS,status:()=>current}},session,
    {expected,op,org,request:crypto.randomUUID()},'scope');
  assert.deepEqual(await run('issue',null),publicLink);
  assert.deepEqual(await run('resume',order),publicLink);
  await assert.rejects(run('issue',order));
  await assert.rejects(run('resume',{...order,ref:'other'}));
  await assert.rejects(run('resume',order,owner));
});
test('team activation requires matching authorized paid rows and a delivered receipt',async()=>{
  for(const [patch,state] of [[{},'acknowledged'],[{delivered:null},'pending'],[{receipt:'review'},'review'],
    [{id:'other'},undefined],[{amount:2},undefined],[{state:'ready'},undefined]]){
    const board={requests:[{status:'paid',order_id:id,amount:1}]};
    const service={operations:async args=>{
      assert.deepEqual(args,{op:'orders',actor:owner,scope:org});
      return {orders:[{id,amount:1,state:'paid',receipt:'matched',activation:'acknowledged',delivered:123,items:['private'],...patch}]};
    }};
    const result=await withActivation({ORDERS:service},org,owner,board);
    assert.equal(result.requests[0].activation,state);
    assert.doesNotMatch(JSON.stringify(result),/private|items|other/);
  }
});
