// Full local owner, signed inbox, isolated reader and PostgreSQL simulation.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {ownerFixture} from './annual-owner-fixture.mjs';

async function scenario(loseFirstResponse,run){
 const f=await ownerFixture({loseFirstResponse});
 try{
  await f.db.exec(f.sql('annual-expiry-review'));
  await f.db.exec(f.sql('annual-notification-recovery'));
  await f.enable();
  const response=await fetch(f.base+'/annual-review',{method:'POST',headers:f.headers,
   body:JSON.stringify({revision:0,version:1,staffSeats:2,additionalDatabaseGb:1,managedStorageTb:0})});
  assert.equal(response.status,200);
  const {revision,version,annualMinor:amount}=await response.json();
  const start={action:'start',revision,version,amount,lastInvoice:null};
  assert.equal((await f.call(start)).status,loseFirstResponse?503:200);
  const claim=async()=>(await f.db.query('select * from tw_billing_private.annual_checkout_claims_v1')).rows[0];
  const original=await claim();
  const untouched=async()=>{
   await f.process();
   assert.deepEqual(await claim(),original);
   assert.deepEqual((await f.ok()).receipts,[]);
   assert.equal(await f.access(),null);
  };
  await run(f,original,claim,untouched);
  assert.equal((await f.call(start)).status,409);
  assert.equal(f.posts(),1);
 }finally{await f.close();}
}

for(const method of ['POST','GET'])await scenario(method,async(f,original,claim,untouched)=>{
 assert.equal(original.bound,false);
 assert.equal(original.checkout_id,method==='POST'?null:'cs_local_1');
 const paid=f.attempt('paid');
 await f.notify(paid); // A direct event alone does not identify the order.
 await f.notify(paid,false,true);
 assert.equal((await f.recover()).checked,0);
 await untouched();
 await f.notify(paid,true,true);
 await f.notify(paid,true,true);
 await f.notify(paid,true,true,{eventId:'evt_duplicate'});
 await f.db.query("update tw_identity.memberships set status='inactive'");
 assert.equal((await f.recover()).unresolved,1);
 await f.db.query("update tw_identity.memberships set status='active'");
 await untouched();

 for(const patch of [{mac:'0'.repeat(64)},{authorization:'0'.repeat(64)},{envelope:'{}'}]){
  assert.equal((await f.recover(proof=>({...proof,...patch}))).unresolved,1);
  await untouched();
 }
 const at=paid.attributes.paid_at;
 for(const patch of [{amount:1},{source:{type:'card'}},{paid_at:at-10},{disputed:true},{refunds:[{}]}]){
  f.attempt('paid',{paid_at:at,...patch});
  assert.equal((await f.recover()).unresolved,1);
  await untouched();
 }
 f.attempt('paid',{paid_at:at});
 assert.equal((await f.recover(undefined,async()=>{throw Error('Interrupted read');})).unresolved,1);
 await untouched();
 // Failure to queue proof must roll back the restored binding too.
 if(method==='POST'){
  await f.db.exec('alter table tw_annual_monitoring.evidence_v1 add constraint simulate_queue_error check (false)');
  assert.equal((await f.recover()).unresolved,1);
  await untouched();
  await f.db.exec('alter table tw_annual_monitoring.evidence_v1 drop constraint simulate_queue_error');
 }
 const restored=await f.recover();
 assert.equal(restored.checked,1);
 assert.equal(restored.unresolved,0);
 assert.equal((await claim()).bound,true);
 assert.equal((await claim()).checkout_id,'cs_local_1');
 assert.equal((await claim()).invoice_id,original.invoice_id);
 assert.deepEqual((await f.ok()).receipts,[]);
 assert.equal(await f.access(),null);
 await f.recover();await f.monitor();
 await f.process();await f.process();
 const status=await f.ok();
 assert.equal(status.pending,null);
 assert.equal(status.receipts.length,1);
 assert.equal(status.receipts[0].invoiceId,original.invoice_id);
 assert.equal(status.receipts[0].amount,original.amount);
 assert.equal((await f.access()).staff_seats,2);
 assert.equal((await f.recover()).unresolved,0);
 assert.equal((await f.recover()).checked,0);
 await f.notify(paid,true,true,{eventId:'evt_delayed'});
 assert.equal((await f.recover()).unresolved,0);
 await f.process();
 assert.deepEqual(await f.ok(),status);
 console.log('PASS lost '+method+' response, exact hosted recovery, one receipt and unchanged access on duplicate delivery');
});

await scenario('POST',async(f,original,claim,untouched)=>{
 const paid=f.attempt('paid');
 await f.notify(paid,true,true,{eventId:'evt_unknown',reference:'tw-'+randomUUID()});
 let reads=0;
 const read=async(url,init)=>{reads++;return f.provider(url,init);};
 assert.equal((await f.recover(undefined,read)).unresolved,1);
 assert.equal(reads,0);
 await f.notify(paid,true,true);
 await f.notify(paid,true,true,{eventId:'evt_conflict',checkoutId:'cs_other'});
 assert.equal((await f.recover(undefined,read)).unresolved,2);
 assert.equal(reads,0);
 await untouched();
 console.log('PASS unknown invoices and competing checkout IDs remain unresolved without a provider call');
});

await scenario('POST',async(f,original,claim,untouched)=>{
 const paid=f.attempt('paid',{amount:original.amount+1});
 await f.notify(paid,true,true);
 f.attempt('paid',{paid_at:paid.attributes.paid_at});
 assert.equal((await f.recover()).unresolved,1);
 await untouched();
 console.log('PASS a different signed amount cannot be repaired by a matching provider total');
});

await scenario(undefined,async(f,original)=>{
 f.expire();
 const target={invoiceId:original.invoice_id,checkoutId:original.checkout_id,payableMinor:original.amount,
   createdAt:Math.floor(new Date(original.started).getTime()/1000)*1000};
 const caseId=randomUUID();
 const approval=await f.reviewExpiry(target,{caseId,outcome:'confirmed-unpaid'});
 await f.db.query('select tw_billing_private.archive_unpaid_annual_v1($1,$2,$3,$4)',
  [target.invoiceId,caseId,approval.envelope,approval.mac]);
 const paid=f.attempt('paid');
 await f.notify(paid,true,true);
 assert.equal((await f.recover(proof=>{
  assert.equal(JSON.parse(proof.envelope).type,'talaworks.annual.archived-payment.v1');
  return proof;
 })).unresolved,0);
 assert.equal((await f.recover()).unresolved,0);
 assert.equal((await f.recover()).checked,0);
 const held=await f.db.query('select invoice_id,payment_id from tw_billing_private.annual_late_payment_review_v1');
 assert.deepEqual(held.rows,[{invoice_id:original.invoice_id,payment_id:paid.id}]);
 await f.process();
 assert.equal(await f.access(),null);
 assert.deepEqual((await f.ok()).receipts,[]);
 console.log('PASS verified archived payment enters review once without reviving the retired order');
});

// An unresolved first page must not starve the next invoice. Unlike a
// historic unlinked payment, the hosted event carries an exact reference.
await scenario('POST',async(f,original)=>{
 const paid=f.attempt('paid');
 for(let i=0;i<8;i++){
  await f.notify(paid,true,true,{eventId:'evt_unknown_'+i,checkoutId:'cs_old_'+i,
   reference:'tw-00000000-0000-0000-0000-00000000000'+i});
 }
 await f.notify(paid,true,true);
 const first=await f.recover();
 assert.equal(first.unresolved,8);
 assert.equal(first.more,true);
 assert.equal(await f.access(),null);
 const second=await f.recover();
 assert.equal(second.checked,1);
 assert.equal(second.unresolved,0);
 assert.equal(second.more,false);
 await f.process();
 assert.deepEqual((await f.ok()).receipts.map(r=>r.invoiceId),[original.invoice_id]);
 console.log('PASS unmatched first page cannot starve a later recoverable checkout');
});

await scenario('POST',async(f,original,claim,untouched)=>{
 const paid=f.attempt('paid');
 await f.notify(paid,true,true);
 const run=await f.recover(undefined,async(url,init)=>{
  const response=await f.provider(url,init);
  await f.notify(paid,true,true,{eventId:'evt_second',checkoutId:'cs_changed'});
  return response;
 });
 assert.equal(run.unresolved,1);
 await untouched();
 console.log('PASS a competing event delivered during readback blocks recovery');
});
