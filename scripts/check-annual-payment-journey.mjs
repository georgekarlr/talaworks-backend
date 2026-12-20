import assert from 'node:assert/strict';
import {fixture} from './annual-checkout-fixture.mjs';
const signal=new AbortController().signal;
function requests(f){
  const headers={'content-type':'application/json',origin:f.origin,authorization:'Bearer synthetic-access-token-owner','x-talaworks-contract':'2026-11-30.v1'};
  return async(path,body,expected=200)=>{
    const res=await fetch(f.base+'/'+path,{headers,...body?{method:'POST',body:JSON.stringify(body)}:{}});
    const result=await res.json();
    assert.equal(res.status,expected,JSON.stringify(result));
    return result;
  };
}
const f=await fixture();
try{
  const request=requests(f);
  const command=(body,status)=>request('annual-checkout',body,status);
  const status=()=>request('annual-payment');
  const saved=await request('annual-review',{revision:0,version:1,staffSeats:9,managedStorageTb:1,additionalDatabaseGb:5});
  assert.equal(saved.annualMinor,4083120);
  const start={action:'start',lastInvoice:null,revision:1,version:1,amount:saved.annualMinor};
  await command({...start,principalId:f.user},400);
  await command({...start,amount:99},400);
  await command({...start,amount:start.amount+1},409);
  await command({...start,version:2},409);
  assert.equal(f.posts(),0);
  assert.equal((await command(start)).status,'checkout');
  assert.equal(f.amount(),4083120);
  await command(start,409);
  const pending=(await status()).pending;
  const check={action:'check',started:pending.started,amount:pending.amount};
  await command({...check,started:new Date(0).toISOString()},409);
  assert.equal((await command(check)).status,'resume');
  await assert.rejects(f.billing.execute({organizationId:f.org,principalId:crypto.randomUUID()},check,signal));
  await assert.rejects(f.billing.reconcilePage('invalid',signal));
  const failed=f.attempt('failed');await f.notify(failed);
  assert.equal((await command(check)).status,'retry');
  await request('annual-review',{revision:1,version:1,staffSeats:0,managedStorageTb:0,additionalDatabaseGb:0});
  assert.equal((await command({...check,action:'resume'})).status,'checkout');
  assert.equal(f.posts(),1);
  const paid=f.attempt('paid');
  await f.notify(paid,false);
  await f.notify(paid,false,true);
  await command(check,503);
  assert.equal((await f.scheduled()).unresolved,1);
  assert.equal((await status()).receipts.length,0);
  await f.notify(paid);await f.notify(paid);await f.notify(paid,true,true);
  f.attempt('paid',{amount:1});await command(check,503);
  f.attempt('paid',{disputed:true});await command(check,503);
  f.attempt('paid',{refunds:[{}]});await command(check,503);
  assert.equal((await status()).receipts.length,0);
  f.attempt('paid');
  const batch=await f.scheduled();
  assert.equal(batch.confirmed,1);
  assert.equal((await f.scheduled()).checked,0);
  await f.notify(failed);
  const confirmed=await status();
  assert.equal(confirmed.pending,null);
  assert.equal(confirmed.receipts.length,1);
  assert.equal(confirmed.receipts[0].amount,4083120);
  const term=await f.access();
  assert.deepEqual([term.staff_seats,term.database_bytes,term.file_bytes],[9,6000000000,1001000000000]);
  await command(check,409);
  const latest=await request('annual-review');
  await command({...start,revision:latest.revision,amount:latest.annualMinor},409);
  assert.equal(f.posts(),1);
  console.log('PASS owner review, stale totals, failed attempt, same checkout, signed delivery, provider checks, scheduled recovery, one receipt and annual access');
}finally{await f.close();}

const closed=await fixture(false);
try{
  const request=requests(closed);
  assert.equal((await request('annual-payment')).checkoutAvailable,undefined);
  await request('annual-checkout',{},503);
  assert.equal(closed.posts(),0);
  console.log('PASS closed deployment has read-only status and no checkout side effects');
}finally{await closed.close();}

const expired=await fixture();
try{
  const request=requests(expired);
  const plan=await request('annual-review',{revision:0,version:1,staffSeats:0,managedStorageTb:0,additionalDatabaseGb:0});
  await request('annual-checkout',{action:'start',lastInvoice:null,amount:plan.annualMinor,version:plan.version,revision:plan.revision});
  const {started,amount}=(await request('annual-payment')).pending;
  const resume=()=>request('annual-checkout',{action:'resume',started,amount});
  expired.attempt('processing');
  assert.equal((await resume()).status,'waiting');
  expired.attempt('processing',{status:'failed'});
  expired.expire();
  assert.equal((await resume()).status,'expired');
  assert.equal((await expired.scheduled()).unresolved,1);
  assert.equal((await request('annual-payment')).receipts.length,0);
  assert.equal(expired.posts(),1);
  console.log('PASS processing and expired checkouts cannot reopen or create a second payment');
}finally{await expired.close();}
