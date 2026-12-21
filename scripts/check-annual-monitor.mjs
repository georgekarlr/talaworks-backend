// Run only in the disposable, in-process provider and PostgreSQL fixture.
import assert from 'node:assert/strict';
import {createHmac,randomBytes} from 'node:crypto';
import {fixture} from './annual-checkout-fixture.mjs';
import {monitorAnnualClaims} from '../src/billing/annual-monitor.ts';
import {reviewAnnualCheckout} from '../src/billing/annual-evidence.ts';
const f=await fixture(true,true);
const {db,query,sql,inbox,provider}=f;
const key=randomBytes(32);
const env={PAYMONGO_NOTIFICATIONS:inbox,PAYMONGO_SECRET_KEY:'sk_live_'+'local_provider',TALAWORKS_ANNUAL_PROOF_KEY:key.toString('hex')};
const run=async(change=()=>{})=>{
  await db.exec('set session authorization tw_annual_monitor');
  try{
    await assert.rejects(db.query('select * from tw_billing_private.annual_checkout_claims_v1'));
    await assert.rejects(db.query('select * from tw_annual_monitoring.verifier_v1'));
    await assert.rejects(db.query('select tw_annual_monitoring.process_v1()'));
    await assert.rejects(db.query('select * from tw_annual_monitoring.evidence_v1'));
    await assert.rejects(db.query('delete from tw_annual_monitoring.evidence_v1'));
    await assert.rejects(db.query('update tw_annual_monitoring.evidence_v1 set mac=mac'));
    await assert.rejects(db.query('select * from tw_annual_monitoring.outcomes_v1'));
    return await monitorAnnualClaims(inbox,query,{async reviewAnnualCheckout(target){
      const result=await reviewAnnualCheckout(env,target,provider);
      if(result.status==='verified')change(result);
      return result;
    }});
  }finally{await db.exec('set session authorization postgres');}
};
// Even an authentic signature must correspond to a fresh, exact, open claim.
const signedChange=fields=>proof=>{
  proof.envelope=JSON.stringify({...JSON.parse(proof.envelope),...fields});
  proof.mac=createHmac('sha256',key).update(proof.envelope).digest('hex');
};
const processProofs=async()=>{
  await db.exec('select tw_annual_monitoring.process_v1()');
  return (await db.query('select settled::int,rejected::int,errors::int from tw_annual_monitoring.outcomes_v1')).rows[0];
};
try{
  await db.exec('create schema extensions;create extension pgcrypto with schema extensions;');
  await db.exec(sql('annual-monitor'));
  await db.exec(sql('annual-evidence'));
  await db.query('insert into tw_annual_monitoring.verifier_v1(secret) values($1)',[key]);
  const request=async(path,body)=>{
    const headers={'content-type':'application/json',origin:f.origin,authorization:'Bearer synthetic-access-token-owner','x-talaworks-contract':'2026-11-30.v1'};
    const res=await fetch(f.base+'/'+path,{headers,...body?{method:'POST',body:JSON.stringify(body)}:{}});
    assert.equal(res.status,200);return res.json();
  };
  assert.equal((await run()).checked,0);
  const p=await request('annual-review',{revision:0,version:1,staffSeats:4,managedStorageTb:1,additionalDatabaseGb:2});
  await request('annual-checkout',{action:'start',lastInvoice:null,revision:p.revision,version:p.version,amount:p.annualMinor});
  assert.equal((await run()).checked,1);
  const paid=f.attempt('paid');
  assert.equal((await run()).unresolved,1);
  await f.notify(paid,true,true);
  await run(proof=>{proof.envelope+=' ';});
  const now=Math.floor(Date.now()/1000);
  const invalid=[{issued:now-901},{issued:now+300},{amount:p.annualMinor+1},
    {checkout:'cs_unrelated'},{merchant:'other-service'},{currency:'USD'}];
  for(const fields of invalid)await run(signedChange(fields));
  assert.deepEqual(await processProofs(),{settled:0,rejected:invalid.length+1,errors:0});
  assert.equal((await request('annual-payment')).receipts.length,0);
  assert.equal((await run()).unresolved,0);
  await run();
  assert.deepEqual(await processProofs(),{settled:1,rejected:invalid.length+2,errors:0});
  assert.equal((await run()).checked,0);
  assert.equal((await request('annual-payment')).receipts.length,1);
  assert.equal((await f.access()).staff_seats,4);
  assert.equal(f.posts(),1);
  console.log('PASS restricted monitor, missing event, tampered proof, duplicate proof, one receipt and correct access');
}finally{await f.close();}
