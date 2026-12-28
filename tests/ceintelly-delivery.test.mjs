import {test} from 'node:test';
import assert from 'node:assert/strict';
import {deliver} from '../deployment/ceintelly/activation.mjs';
import tala from '../deployment/ceintelly/tala.mjs';
test('TalaWorks sends only a server-verified saved annual quote to Ceintelly',async t=>{
 const org=crypto.randomUUID(),owner=crypto.randomUUID();
 const review={organizationId:org,version:1,savedVersion:1,revision:2,currency:'PHP',months:12,
  staffSeats:2,additionalDatabaseGb:1,managedStorageTb:0,annualMinor:13000,
  savedAt:'2026-12-26T06:30:00Z',prices:{staff:1000,database:1000,files:4000,base:10000}};
 let ownerOk=true;
 const requests=[];
 const original=globalThis.fetch;
 const orderId=crypto.randomUUID();
 globalThis.fetch=async(url,init)=>{
   assert.ok(url.endsWith('/rpc/tw_ceintelly_v1'));
   const {p}=JSON.parse(init.body);
   assert.equal(p.action,'bind');assert.equal(p.organization_id,org);assert.equal(p.account_id,owner);
   assert.equal(p.intent,'pi_example');
   return Response.json({bound:p.id});
 };
 t.after(()=>{globalThis.fetch=original});
 const env={TW_TOKEN:'fixture',SUPABASE_PUBLISHABLE_KEY:'fixture',API:{async fetch(request){
   assert.equal(request.headers.get('cf-connecting-ip'),'192.0.2.45');
   assert.equal(new URL(request.url).origin,'https://talaworks-api.ceintelly.com');
   if(request.url.endsWith('/annual-review'))return Response.json(review);
   if(request.url.endsWith('/annual-payment'))return Response.json({organizationId:org,currency:'PHP',pending:null});
   return Response.json({organization:{organizationId:org,ownerPrincipalId:owner,status:'active',subscription:{access:'expired'}},
      permissions:{isActiveOwner:ownerOk}});
 }},ORDERS:{enabled:async()=>true,status:async()=>null,open:async(...args)=>{
   requests.push(args);return {state:'ready',id:orderId,intent:'pi_example'};
 }}};
 const send=amount=>tala.fetch(new Request('https://talaworks.ceintelly.com/ceintelly-qrph',{
  method:'POST',headers:{'cf-connecting-ip':'192.0.2.45',authorization:'Bearer fixture',origin:'https://talaworks.ceintelly.com','content-type':'application/json'},
  body:JSON.stringify({action:'open',org,account_id:crypto.randomUUID(),organization_id:crypto.randomUUID(),amount,revision:2,version:1})
 }),env);
 assert.equal((await send(1)).status,409);
 ownerOk=false;assert.equal((await send(13000)).status,403);
 ownerOk=true;assert.equal((await send(13000)).status,200);
 assert.equal((await send(13000)).status,200);
 assert.equal(requests.length,2);assert.deepEqual(requests[0],requests[1]);
 assert.deepEqual(requests[0].slice(2,4),[13000,[2,1,0]]);
 assert.equal(requests[0][4].account_id,owner);assert.equal(requests[0][4].organization_id,org);
 assert.match(requests[0][4].idempotency_key,/^[a-f0-9]{64}$/);
});
test('inactive TalaWorks collection does not issue a provider request',async()=>{
 const response=await tala.fetch(new Request('https://talaworks.ceintelly.com/ceintelly-qrph'),{ORDERS:{enabled:async()=>false}});
 assert.deepEqual(await response.json(),{available:false});
});

test('TalaWorks only acknowledges committed matching receipts, including a retry after lost acknowledgement',async t=>{
 const plan=[1,0,2];
 const identity={account_id:crypto.randomUUID(),organization_id:crypto.randomUUID(),idempotency_key:'c'.repeat(64)};
 const order={...identity,id:crypto.randomUUID(),ref:'d'.repeat(64),purpose:'annual',amount:10000,intent:'pi_example'};
 const o={...order,paid_at:1700000000,paid_id:'pay_example',event:'evt_tala'};
 const calls=[];
 const service={ORDERS:{pending:async()=>[{...order,state:'paid',paidAt:o.paid_at,payment:o.paid_id,event:o.event,plan}],
   applied:async(...args)=>{calls.push(args);if(calls.length===1)throw Error('commit response lost')}}};
 await deliver(service,async()=>({}));assert.equal(calls.length,0);
 const apply=async(_,p)=>{
   assert.equal(p.action,'settle');assert.equal(p.account_id,identity.account_id);assert.equal(p.organization_id,identity.organization_id);assert.equal(p.event,'evt_tala');
   return {applied:p.id,payment:p.payment};
 };
 await deliver(service,apply);await deliver(service,apply);
 assert.deepEqual(calls,Array(2).fill([o.id,o.ref,o.paid_id,identity]));
});

test('billing is owner-only and only the stored profile reaches a private order',async t=>{
  const org=crypto.randomUUID(),owner=crypto.randomUUID();
  const profile={kind:'business',buyer:'Example',email:'a@example.test',address:'Cebu',tin:'123-456-789',branch:'00001',revision:1};
  let allowed=false,reads=0,opened=0;
  const original=globalThis.fetch;
  t.after(()=>{globalThis.fetch=original});
  globalThis.fetch=async(url,init)=>{
    const {p}=JSON.parse(init.body);
    if(p.action==='bind')return Response.json({bound:p.id});
    reads++;
    assert.ok(url.endsWith('/rpc/tw_ceintelly_billing_v1'));
    assert.equal(p.account_id,owner);assert.equal(p.organization_id,org);
    if(p.action==='save'&&p.profile.revision!==0)return Response.json({conflict:true});
    return Response.json({profile});
  };
  const env={BILLING_PROFILES:'yes',TW_TOKEN:'fixture',SUPABASE_PUBLISHABLE_KEY:'fixture',
    API:{async fetch(req){
      assert.equal(req.headers.get('cf-connecting-ip'),'192.0.2.45');
      if(req.url.endsWith('/annual-payment'))return Response.json({organizationId:org,pending:null,currency:'PHP'});
      if(req.url.endsWith('/annual-review'))return Response.json({organizationId:org,months:12,revision:2,version:1,
        savedVersion:1,currency:'PHP',savedAt:'2026-12-26',annualMinor:10000,staffSeats:0,additionalDatabaseGb:0,
        managedStorageTb:0,prices:{base:10000,staff:100,database:100,files:100}});
      return Response.json({organization:{organizationId:org,ownerPrincipalId:owner,displayName:'Office',status:'active',
        subscription:{access:'expired'}},permissions:{isActiveOwner:allowed}});
    }},
    ORDERS:{enabled:async()=>true,status:async()=>null,openWithBilling:async(ref,scope,amount,plan,identity,billing)=>{
      opened++;
      assert.deepEqual(billing,{...profile,organization:'Office'});
      return {state:'ready',id:crypto.randomUUID(),intent:'pi_example',ticket:'opaque'};
    }}};
  const send=(action,extra={})=>tala.fetch(new Request('https://talaworks.ceintelly.com/ceintelly-qrph',{
    method:'POST',headers:{'cf-connecting-ip':'192.0.2.45',authorization:'Bearer fixture',origin:'https://talaworks.ceintelly.com','content-type':'application/json'},
    body:JSON.stringify({action,org,account_id:crypto.randomUUID(),...extra})
  }),env);
  assert.equal((await send('billingRead')).status,403);
  assert.equal(reads,0);
  allowed=true;
  assert.equal((await send('billingSave',{profile:{...profile,email:'bad'}})).status,422);
  assert.equal((await send('billingSave',{profile:{...profile,kind:undefined}})).status,422);
  assert.equal((await send('billingSave',{profile})).status,409);
  assert.equal((await send('billingSave',{profile:{...profile,revision:0}})).status,200);
  const payload={revision:2,version:1,amount:10000,profile:{buyer:'Injected'}};
  assert.equal((await send('open',{...payload,billingRevision:2})).status,409);
  assert.equal(opened,0);
  const order=await send('open',{...payload,billingRevision:1});
  assert.equal(order.status,200);assert.equal(opened,1);
  assert.equal((await order.text()).includes(profile.email),false);
});
