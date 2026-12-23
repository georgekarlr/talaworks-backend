import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {ownerFixture} from './annual-owner-fixture.mjs';
const f=await ownerFixture();
const {org,headers,sign,step,privateEnv,call,ok}=f;
try{
 const review=await (await fetch(f.base+'/annual-review',{method:'POST',headers,
   body:JSON.stringify({revision:0,version:1,staffSeats:4,managedStorageTb:1,additionalDatabaseGb:2})})).json();
 assert.equal(review.revision,1);
 const start={action:'start',amount:review.annualMinor,version:1,revision:1,lastInvoice:null};
 const fields={...start,type:'talaworks.annual.owner.v1',organizationId:org,principalId:f.user,action:'claim',
   invoice:randomUUID(),issued:Math.floor(Date.now()/1000)};
 assert.equal(call(start,{TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'false'}),undefined);
 assert.equal(call(start,{TALAWORKS_ANNUAL_BILLING:undefined}),undefined);
 for(const value of ['',undefined,'card','gcash','qrph,card','qrph,qrph','QRPH'])
   assert.equal(call(undefined,{PAYMONGO_METHODS:value}),undefined);
 assert.equal((await call(start,{}, {origin:'https://example.org'})).status,403);
 assert.equal((await call(start,{}, {authorization:''})).status,401);
 assert.equal((await call({...start,owner:f.user})).status,400);
 assert.equal((await call({...start,amount:99})).status,400);
 assert.equal((await call({...start,amount:start.amount+1})).status,409);
 assert.equal((await call(start)).status,503); // installation grants no privileges
 await f.enable();
 await assert.rejects(step(sign(fields),{...privateEnv,TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'false'}));
 for(const diff of [{issued:0},{amount:1},{revision:2},{lastInvoice:randomUUID()},{principalId:randomUUID()},{action:'settle'}])
   await assert.rejects(step(sign({...fields,...diff})));
 await assert.rejects(step({...sign(fields),mac:'0'.repeat(64)}));
 assert.equal(f.posts(),0);
 assert.equal((await ok()).checkoutAvailable,true);
 assert.equal((await ok(start)).checkoutUrl,'https://checkout.paymongo.com/fixture');
 assert.equal((await call(start)).status,409);
 await assert.rejects(step(sign(fields)));
 const pending=(await ok()).pending;
 assert.equal(pending.state,'pending');
 const check={action:'check',amount:pending.amount,started:pending.started};
 assert.equal((await ok(check)).status,'resume');
 f.attempt('failed');
 assert.equal((await ok(check)).status,'retry');
 assert.equal((await ok({...check,action:'resume'})).status,'checkout');
 const paid=f.attempt('paid');
 assert.equal((await ok(check)).status,'waiting');
 assert.equal((await ok()).receipts.length,0);
 await f.notify(paid,true,true);await f.notify(paid,true,true);
 assert.equal((await ok(check)).status,'processing');
 assert.equal((await ok()).receipts.length,0);
 await f.process();
 const status=await ok();
 assert.equal(status.pending,null);assert.equal(status.receipts.length,1);
 assert.equal(status.receipts[0].amount,start.amount);
 assert.equal((await f.access()).staff_seats,4);
 assert.equal((await call(start)).status,409);
 await assert.rejects(step(sign({...fields,invoice:randomUUID()})));
 assert.equal(f.posts(),1);
 console.log('PASS owner route, closed gates, signed commands, stale and duplicate requests, same checkout, signed webhook, database settlement, receipt and access');
}finally{await f.close();}
