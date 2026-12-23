// Exercise a second paid term with the same owner and provider fixture.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {ownerFixture} from './annual-owner-fixture.mjs';

const f=await ownerFixture();
// Provider payment times have second precision. Force the two receipts
// to tie, independently of the speed of the machine running this test.
const paidAt=Math.floor(Date.now()/1000)-2;
const quantities={staffSeats:4,additionalDatabaseGb:2,managedStorageTb:1};
const save=async(revision,plan)=>{
 const response=await fetch(f.base+'/annual-review',{method:'POST',headers:f.headers,
  body:JSON.stringify({revision,version:1,...plan})});
 assert.equal(response.status,200);
 return response.json();
};
const start=(plan,lastInvoice)=>({action:'start',amount:plan.annualMinor,version:plan.version,revision:plan.revision,lastInvoice});
async function pay(command,prior){
 assert.equal((await f.ok(command)).status,'checkout');
 const {pending,receipts}=await f.ok();
 assert.equal(receipts.length,prior);
 const check={action:'check',amount:pending.amount,started:pending.started};
 assert.equal((await f.ok(check)).status,'resume');
 const paid=f.attempt('paid',{paid_at:paidAt});
 assert.equal((await f.ok(check)).status,'waiting');
 await f.notify(paid,true,true);
 await f.notify(paid,true,true);
 assert.equal((await f.ok(check)).status,'processing');
 assert.equal((await f.ok(check)).status,'processing');
 assert.equal((await f.ok()).receipts.length,prior);
 const previous=await f.access();
 await f.process();
 await f.process();
 const status=await f.ok();
 assert.equal(status.pending,null);
 assert.equal(status.receipts.length,prior+1);
 assert.equal((await f.call(command)).status,409);
 assert.equal(f.posts(),prior+1);
 return {previous,receipts:status.receipts,term:await f.access()};
}
try{
 await f.enable();
 await f.db.exec('ALTER TABLE tw_billing_private.annual_checkout_claims_v1 ALTER COLUMN started SET DEFAULT to_timestamp('+paidAt+')');
 const first=await pay(start(await save(0,quantities),null),0);
 assert.equal(first.previous,null);
 const original=first.receipts[0];
 const changed=await save(1,{...quantities,staffSeats:5});
 assert.equal((await f.call(start(changed,original.invoiceId))).status,409);
 assert.deepEqual(await f.access(),first.term);
 assert.equal(f.posts(),1);
 const restored=await save(2,quantities);
 assert.equal((await f.call(start(restored,null))).status,409);
 // Give the renewal a different pending timestamp in the same payment second.
 await f.db.exec('ALTER TABLE tw_billing_private.annual_checkout_claims_v1 ALTER COLUMN started SET DEFAULT to_timestamp('+(paidAt+0.5)+')');
 const second=await pay(start(restored,original.invoiceId),1);
 const [renewal,prior]=second.receipts;
 assert.deepEqual(prior,original);
 assert.notEqual(renewal.invoiceId,original.invoiceId);
 assert.equal(renewal.paidAt,prior.paidAt);
 // Also reject a stale previous receipt inside the locked private command,
 // even if the owner opened checkout before another tab settled the renewal.
 const claim={...start(restored,original.invoiceId),type:'talaworks.annual.owner.v1',action:'claim',
  principalId:f.user,organizationId:f.org,invoice:randomUUID(),issued:Math.floor(Date.now()/1000)};
 await assert.rejects(f.step(f.sign(claim)));
 assert.equal(Date.parse(renewal.startsAt),Date.parse(original.endsAt));
 const expected=new Date(original.endsAt);
 const day=expected.getUTCDate();
 expected.setUTCFullYear(expected.getUTCFullYear()+1);
 if(expected.getUTCDate()!==day)expected.setUTCDate(0);
 assert.equal(Date.parse(renewal.endsAt),expected.getTime());
 assert.deepEqual(second.previous,first.term);
 assert.deepEqual(second.term,{...first.term,ends_at:renewal.endsAt});
 assert.equal(f.posts(),2);
 console.log('PASS two annual checkouts, changed package denied, replay denied, two receipts and one contiguous extension with unchanged capacity');
}finally{await f.close();}
