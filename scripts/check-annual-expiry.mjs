// Disposable local exercise. The signed reader and the database owner have
// distinct responsibilities. No production connection or provider traffic.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {ownerFixture} from './annual-owner-fixture.mjs';

const archiveSql='select tw_billing_private.archive_unpaid_annual_v1($1,$2,$3,$4) as value';
const archived='tw_billing_private.annual_unpaid_archive_v1';
const claims='tw_billing_private.annual_checkout_claims_v1';

function conflictingExpiry(f,target,decision){
 return f.reviewExpiry(target,decision,Date.now,async(url,init)=>{
  const response=await (await f.provider(url,init)).json();
  response.data.attributes.payments=[];
  return Response.json(response);
 });
}

async function scenario(run){
 const f=await ownerFixture();
 try{
  const {db,org}=f;
  await db.exec(f.sql('annual-expiry-review'));
  await f.enable();
  const review=async body=>{
   const response=await fetch(f.base+'/annual-review',{headers:f.headers,...body?{method:'POST',body:JSON.stringify(body)}:{}});
   assert.equal(response.status,200);
   return response.json();
  };
  const saved=await review({revision:0,version:1,staffSeats:2,additionalDatabaseGb:1,managedStorageTb:0});
  const start={action:'start',version:saved.version,revision:saved.revision,amount:saved.annualMinor,lastInvoice:null};
  assert.equal((await f.ok(start)).status,'checkout');
  const before=await f.ok();
  const [row]=(await db.query('select to_jsonb(c) as claim from '+claims+' c where org_id=$1',[org])).rows;
  const {claim}=row;
  const target={invoiceId:claim.invoice_id,checkoutId:claim.checkout_id,payableMinor:claim.amount,
   createdAt:Math.floor(Date.parse(claim.started)/1000)*1000};
  const decision={caseId:randomUUID(),outcome:'confirmed-unpaid'};
  const check=()=>f.reviewExpiry(target,decision);
  const archive=async(proof,caseId=decision.caseId)=> (await db.query(archiveSql,
   [target.invoiceId,caseId,proof.envelope,proof.mac])).rows[0].value;
  await run({f,db,review,start,before,target,claim,check,decision,archive});
 }finally{await f.close();}
}

await scenario(async({f,db,review,start,before,target,claim,check,decision,archive})=>{
 await assert.rejects(check()); // the hosted session is still active
 f.attempt('failed',{paid_at:null});
 await assert.rejects(check()); // a failed QR attempt is not session expiry
 f.expire();
 assert.equal((await f.monitor()).unresolved,1);
 const proof=await check();
 const wrongTime=await f.reviewExpiry(target,decision,()=>Date.now()+120000);
 await assert.rejects(archive(wrongTime),/Stale or conflicting/);
 await assert.rejects(archive({...proof,envelope:proof.envelope+' '}),/Invalid expiry proof/);
 await assert.rejects(archive(proof,randomUUID()),/Stale or conflicting/);
 await db.exec('set session authorization tw_annual_monitor');
 try{
  await assert.rejects(archive(proof),/permission denied/);
  await assert.rejects(db.query('select * from '+archived),/permission denied/);
 }finally{await db.exec('set session authorization postgres');}
 await db.query("update tw_identity.memberships set status='inactive'");
 await assert.rejects(archive(proof),/Owner unavailable/);
 await db.query("update tw_identity.memberships set status='active'");
 assert.deepEqual(await f.ok(),before);
 assert.equal((await f.call(start)).status,409);
 assert.equal(f.posts(),1);

 // The user edited the estimate during the review. Invalidate stale forms
 // without reverting those edits, starting checkout or granting access.
 const edited=await review({revision:1,version:1,staffSeats:3,additionalDatabaseGb:1,managedStorageTb:0});
 const stale={...start,revision:edited.revision,amount:edited.annualMinor};
 assert.equal(await archive(proof),target.invoiceId);
 await assert.rejects(archive(proof));
 const rows=(await db.query('select claim,case_id from '+archived)).rows;
 assert.deepEqual(rows,[{claim,case_id:decision.caseId}]);
 assert.equal((await f.ok()).pending,null);
 assert.deepEqual((await f.ok()).receipts,[]);
 assert.equal(await f.access(),null);
 assert.equal((await f.monitor()).checked,0);
 assert.equal((await f.call(stale)).status,409);
 assert.equal((await f.call({action:'resume',amount:start.amount,started:before.pending.started})).status,409);
 const latest=await review();
 assert.equal(latest.staffSeats,3);
 assert.equal(latest.revision,edited.revision+1);
 assert.equal(f.posts(),1);
 const fresh={...stale,revision:latest.revision};
 assert.equal((await f.ok(fresh)).status,'checkout');
 await assert.rejects(db.query('update '+claims+' set checkout_id=$1',[target.checkoutId]),/Retired checkout/);
 await assert.rejects(db.query('update '+claims+' set invoice_id=$1',[target.invoiceId]),/Retired checkout/);
 assert.equal((await f.call(fresh)).status,409);
 assert.equal(f.posts(),2);
 const paid=f.attempt('paid');
 await f.notify(paid,true,true);
 await f.monitor();
 await f.process();
 const settled=await f.ok();
 assert.equal(settled.receipts.length,1);
 assert.notEqual(settled.receipts[0].invoiceId,target.invoiceId);
 assert.equal((await f.access()).staff_seats,3);
});
console.log('PASS reviewed expiry, restricted access, preserved history and edits, stale requests blocked, one fresh checkout');

await scenario(async({f,check,before})=>{
 f.attempt('processing');
 f.expire();
 await assert.rejects(check());
 assert.deepEqual(await f.ok(),before);
 assert.equal(await f.access(),null);
});
console.log('PASS unresolved payment attempts keep expired claims blocked');

await scenario(async({f,check,archive,before,target,decision})=>{
 // The provider first reported paid and the evidence job has not yet run.
 // A later contradictory expired snapshot cannot displace the queued proof.
 const paid=f.attempt('paid');
 await f.notify(paid,true,true);
 assert.equal((await f.monitor()).unresolved,0);
 f.expire();
 await assert.rejects(check());
 const proof=await conflictingExpiry(f,target,decision);
 await assert.rejects(archive(proof),/Stale or conflicting/);
 assert.deepEqual(await f.ok(),before);
 await f.process();
 await f.process();
 assert.equal((await f.ok()).receipts.length,1);
 await assert.rejects(archive(proof));
 assert.equal(f.posts(),1);
});
console.log('PASS queued confirmation wins over conflicting expiry review and settles once');

// Model a paid proof in transit while the expiry decision is committed.
// No new payment or entitlement may be inferred from a contradictory proof.
await scenario(async({f,db,decision,archive,start,review,target})=>{
 const paid=f.attempt('paid');
 await f.notify(paid,true,true);
 const queued=await f.reviewPayment(target);
 assert.equal(queued.status,'verified');
 f.expire();
 const approval=await conflictingExpiry(f,target,decision);
 await archive(approval);
 const insert='insert into tw_annual_monitoring.evidence_v1(envelope,mac) values ($1,$2)';
 const conflicts=async()=> (await db.query(
  'select invoice_id,payment_id from tw_billing_private.annual_late_payment_review_v1')).rows;
 await db.query(insert,[queued.envelope,'0'.repeat(64)]);
 await f.process();
 assert.deepEqual(await conflicts(),[]);
 for(let i=0;i<2;i++){
  await db.query(insert,[queued.envelope,queued.mac]);
  await f.process();
 }
 assert.deepEqual(await conflicts(),[{invoice_id:target.invoiceId,payment_id:paid.id}]);
 assert.equal(await f.access(),null);
 assert.deepEqual((await f.ok()).receipts,[]);
 assert.equal((await f.call({...start,revision:(await review()).revision})).status,503);
 assert.equal(f.posts(),1);
});
console.log('PASS delayed signed proof retained once for review, forged proof ignored, new checkout blocked');
