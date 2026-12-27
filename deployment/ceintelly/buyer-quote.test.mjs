import test from 'node:test';
import assert from 'node:assert/strict';
import {validate} from './profile.mjs';
import {organizationCart} from './cart.mjs';
import {billingTeam} from './team.mjs';
const org={organizationId:crypto.randomUUID(),ownerPrincipalId:crypto.randomUUID(),displayName:'Fixture'};
const profile={buyer:'Fixture',kind:'business',tin:'000000000',branch:'',email:'a@example.invalid',address:'Test',revision:2};
test('business name, TIN and address required, rate injection rejected',()=>{
 for(const kind of ['business','institution','government']){
  assert.equal(validate({...profile,kind}).kind,kind);
  for(const patch of [{buyer:''},{address:' '},{tin:''},{bp:200}])assert.equal(validate({...profile,kind,...patch}),null);
 }
});
test('new quotes bind the owner, organization, profile revision and service split',async t=>{
 t.mock.method(globalThis,'fetch',async url=>Response.json(url.endsWith('billing_v1')?{profile}:{spans:[]}));
 let revision=2;
 const env={TW_TOKEN:'test',SUPABASE_PUBLISHABLE_KEY:'test',ORDERS:{
  cartPrice:async()=>({days:1,lines:[],gross:12000,totalMinor:10975}),
  buyerQuote:async(id,p,n)=>{assert.equal(id.account_id,org.ownerPrincipalId);assert.equal(id.organization_id,org.organizationId);assert.equal(n,10975);return {revision,cash:10755}},
  openCart:async(...args)=>{assert.equal(args.at(-1).quote.cash,10755);return {id:'fake',ticket:'fixture',expires:Date.now()/1000+10,state:'ready'}}
 }};
 const run=input=>organizationCart(env,org,'scope',input,null,async value=>JSON.stringify(value));
 const input={instant:true,op:'quote',revision:0,attempt:crypto.randomUUID(),billingRevision:2};
 const q=await run(input);assert.equal(q.tax.cash,10755);
 const pay={...input,op:'pay',ref:q.ref,until:q.until};
 assert.equal((await run(pay)).id,'fake');
 revision++;await assert.rejects(run(pay));
});
test('a delegated approval with changed tax cannot reserve or issue a payment',async t=>{
 const actor=crypto.randomUUID(),ops=[];
 t.mock.method(globalThis,'fetch',async(url,opts)=>{
  const op=JSON.parse(opts.body).p.data.op;ops.push(op);
  return Response.json(op==='context'?{owner:org.ownerPrincipalId,refs:[],rights:['pricing','details']}:
   {snapshot:{buyer:profile,price:{totalMinor:10975},days:1,tax:{revision:1}}});
 });
 const env={TW_TOKEN:'fixture',SUPABASE_PUBLISHABLE_KEY:'fixture',BILLING_PROFILES:'yes',ORDERS:{
  status:async()=>null,enabled:async()=>true,teamRecords:async()=>({current:true,days:1}),buyerQuote:async()=>({revision:2})
 }};
 await assert.rejects(billingTeam(env,async()=>({principal:{principalId:actor,accountState:'active'},session:{principalId:actor}}),
   {org:org.organizationId,op:'issue',expected:actor},'scope'),/Refresh billing access/);
 assert.deepEqual(ops,['context','inspect']);
});
