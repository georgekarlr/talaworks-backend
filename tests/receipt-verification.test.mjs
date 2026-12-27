import {test} from 'node:test';
import assert from 'node:assert/strict';
import {deliver} from '../deployment/ceintelly/activation.mjs';

const order={id:crypto.randomUUID(),payment:'pay_fixture',paidAt:1800,ref:'a'.repeat(64),account_id:crypto.randomUUID(),
 organization_id:crypto.randomUUID(),idempotency_key:'a'.repeat(64),amount:300,intent:'pi_fixture',state:'paid',
 purpose:'annual',plan:{version:3,lines:[{key:'base'},{key:'seat'}]}};

test('partial delivery, lost acknowledgement and replay keep one purchase',async t=>{
 const issues=[],receipts=new Set();
 let acks=0;
 const env={TW_TOKEN:'fixture',SUPABASE_PUBLISHABLE_KEY:'fixture',ORDERS:{
  pending:async()=>[order],operations:async input=>issues.push(input.phase),
  applied:async(id,ref,payment,identity)=>{
   assert.equal(identity.organization_id,order.organization_id);
   assert.deepEqual([id,ref,payment],[order.id,order.ref,order.payment]);
   if(++acks===1)throw Error('response lost');
  }
 }};
 t.mock.method(globalThis,'fetch',async(url,init)=>{
  assert.ok(url.endsWith('/rpc/tw_renewal_v2'));
  const {p}=JSON.parse(init.body);
  assert.equal(p.paidAt,order.paidAt);
  if(receipts.size)receipts.add('seat');
  receipts.add('base');
  return Response.json({applied:receipts.size===2?p.id:null,payment:p.payment,pending:2-receipts.size});
 });
 await deliver(env);assert.equal(acks,0);
 await deliver(env);await deliver(env);
 assert.deepEqual(issues,['grant','acknowledgement']);
 assert.equal(receipts.size,2);assert.equal(acks,2);
});
