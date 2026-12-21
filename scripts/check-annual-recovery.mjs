// Offline owner, webhook, restricted monitor and settlement in one disposable fixture.
import assert from 'node:assert/strict';
import {ownerFixture} from './annual-owner-fixture.mjs';

async function scenario(loseFirstResponse,exercise){
 const f=await ownerFixture({loseFirstResponse});
 try{
  await f.enable();
  const saved=await fetch(f.base+'/annual-review',{method:'POST',headers:f.headers,
   body:JSON.stringify({revision:0,version:1,staffSeats:2,additionalDatabaseGb:1,managedStorageTb:0})});
  assert.equal(saved.status,200);
  const {revision,version,annualMinor:amount}=await saved.json();
  const start={action:'start',revision,version,amount,lastInvoice:null};
  assert.equal((await f.call(start)).status,loseFirstResponse?503:200);
  const {pending}=await f.ok();
  assert.equal(pending.state,loseFirstResponse?'checking':'pending');
  const command=action=>f.ok({action,amount,started:pending.started});
  await exercise(f,command);
  assert.equal((await f.call(start)).status,409);
  assert.equal(f.posts(),1,'recovery must never create another checkout');
 }finally{await f.close();}
}

async function stillPending(f){
 await f.process();
 const state=await f.ok();
 assert.ok(state.pending);
 assert.deepEqual(state.receipts,[]);
 assert.equal(await f.access(),null);
}

await scenario('POST',async(f,command)=>{
 // The provider accepted creation but the response with its identifier was lost.
 for(const action of ['check','resume'])assert.equal((await command(action)).status,'waiting');
 assert.equal((await f.monitor()).checked,0);
 await stillPending(f);
});
console.log('PASS missing checkout identifier stays pending without a second creation');

await scenario('GET',async(f,command)=>{
 // The checkout identifier was persisted before the initial readback failed.
 assert.equal((await command('check')).status,'resume');
 assert.equal((await command('resume')).status,'checkout');
 assert.equal((await f.ok()).pending.state,'pending');
 const failed=f.attempt('failed');
 await f.notify(failed);
 assert.equal((await command('check')).status,'retry');
 assert.equal((await command('resume')).status,'checkout');
 // The owner leaves. Only the scheduled monitor and settlement job run.
 const paid=f.attempt('paid');
 assert.equal((await f.monitor()).unresolved,1);
 await stillPending(f);
 await f.notify(paid,true,true);
 await f.notify(paid,true,true);
 // A signed event alone cannot override the independent QR Ph source check.
 f.attempt('paid',{source:{type:'card'},paid_at:paid.attributes.paid_at});
 assert.equal((await f.monitor()).unresolved,1);
 await stillPending(f);
 f.attempt('paid',{paid_at:paid.attributes.paid_at});
 for(let i=0;i<2;i++)assert.equal((await f.monitor()).unresolved,0);
 await f.process();
 const settled=await f.ok();
 assert.equal(settled.pending,null);
 assert.equal(settled.receipts.length,1);
 const term=await f.access();
 assert.equal(term.staff_seats,2);
 assert.equal(Date.parse(term.ends_at),Date.parse(settled.receipts[0].endsAt));
 await f.notify(failed);
 await f.notify(paid);
 assert.equal((await f.monitor()).checked,0);
 await f.process();
 assert.deepEqual(await f.ok(),settled);
 assert.deepEqual(await f.access(),term);
});
console.log('PASS saved checkout recovered, delayed notification settled once without an owner tab, late failure ignored');

await scenario(undefined,async(f,command)=>{
 f.expire();
 assert.equal((await command('resume')).status,'expired');
 assert.equal((await f.monitor()).unresolved,1,'expired claims need review');
 await stillPending(f);
 // Conflicting evidence after expiry must not grant access or release the claim.
 await f.notify(f.attempt('paid'),true,true);
 assert.equal((await f.monitor()).unresolved,1);
 await stillPending(f);
});
console.log('PASS expired session and conflicting late payment stay unresolved');
