// Offline only. The fixture owns the payment inbox, disposable database
// and simulated read-only refund record. Never contacts a live provider.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {ownerFixture} from './annual-owner-fixture.mjs';

const f=await ownerFixture({storage:true});
const {db,org}=f;
const rows=async(sql,args=[])=>(await db.query(sql,args)).rows;
const queue=()=>rows('select * from tw_billing_private.late_payment_queue_v1 order by received_at');
const audit=()=>rows('select case_id,invoice_id,payment_id from tw_billing_private.late_payment_resolutions_v1');
const review=async body=>{
 const response=await fetch(f.base+'/annual-review',{headers:f.headers,...body?{method:'POST',body:JSON.stringify(body)}:{}});
 assert.equal(response.status,200);
 return response.json();
};
const command=(saved,lastInvoice=null)=>({action:'start',version:saved.version,revision:saved.revision,amount:saved.annualMinor,lastInvoice});
const storage=status=>({action:'start',revision:status.storageOffer.revision,version:status.storageOffer.version,
 amount:status.storageOffer.database,lastInvoice:status.receipts[0].invoiceId,storage:{kind:'database',units:1,extensionId:null}});
async function late(start){
 assert.equal((await f.ok(start)).status,'checkout');
 const [c]=await rows('select * from tw_billing_private.annual_checkout_claims_v1 where not settled');
 const target={invoiceId:c.invoice_id,checkoutId:c.checkout_id,payableMinor:c.amount,
   createdAt:Math.floor(new Date(c.started).getTime()/1000)*1000};
 f.expire();
 const archiveCase=randomUUID();
 const expiry=await f.reviewExpiry(target,{caseId:archiveCase,outcome:'confirmed-unpaid'});
 await rows('select tw_billing_private.archive_unpaid_annual_v1($1,$2,$3,$4)',
  [target.invoiceId,archiveCase,expiry.envelope,expiry.mac]);
 const before=await f.ok();
 const paid=f.attempt('paid');
 await f.notify(paid,true,true);
 assert.equal((await f.recover()).unresolved,0);
 await f.recover();
 const [item]=await queue();
 assert.equal(item.invoice_id,target.invoiceId);
 assert.equal(item.payment_id,paid.id);
 assert.equal(item.archive_case,archiveCase);
 assert.equal((await queue()).length,1);
 const held=await f.ok();
 const {storageOffer,...visible}=before;
 assert.deepEqual(held,{...visible,paymentReview:true,checkoutAvailable:false});
 const legacy=await fetch(f.base+'/annual-payment',{headers:f.headers});
 assert.deepEqual(await legacy.json(),held);
 const record={invoiceId:item.invoice_id,checkoutId:item.checkout_id,paymentId:item.payment_id,
  payableMinor:item.amount,paidAt:item.paid_seconds};
 const caseId=randomUUID();
 const entry={...record,method:'qrph',currency:'PHP',merchant:'talaworks-annual-v1',disputed:false,
   refundedMinor:item.amount,status:'completed',refundId:'refund_'+randomUUID(),refundedAt:item.paid_seconds};
 const sign=(patch={},id=caseId,clock=Date.now)=>f.reviewRefund(record,id,async payment=>{
   assert.equal(payment,item.payment_id);
   return {...entry,...patch};
 },clock);
 const resolve=async(proof,id=caseId)=> (await rows(
   'select tw_billing_private.resolve_late_payment_v1($1,$2,$3,$4,$5) as result',
   [target.invoiceId,paid.id,id,proof.envelope,proof.mac]))[0].result;
 return {record,caseId,entry,archiveCase,sign,resolve,paid,held,before};
}

try{
 for(const migration of ['annual-expiry-review','annual-notification-recovery','annual-late-review'])
  await db.exec(f.sql(migration));
 await f.enable();
 const saved=await review({revision:0,version:1,staffSeats:2,additionalDatabaseGb:0,managedStorageTb:0});
 const {record,caseId,entry,archiveCase,sign,resolve,paid,held}=await late(command(saved));
 const before=await review();
 assert.equal((await f.call(command(before))).status,409);
 assert.equal(f.posts(),1);
 assert.equal(await f.access(),null);
 await assert.rejects(f.reviewRefund(record,caseId,async()=>null));
 await assert.rejects(f.reviewRefund(record,caseId,async()=>{throw Error('offline');}));
 for(const patch of [{refundedMinor:1},{refundedMinor:entry.payableMinor+1},{status:'pending'},{status:'failed'},
   {method:'card'},{merchant:'other'},{currency:'USD'},{disputed:true},{invoiceId:randomUUID()},
   {checkoutId:'cs_other'},{paymentId:'pay_other'},{refundedAt:entry.paidAt-1},{paidAt:entry.paidAt-1},
   {refundedAt:entry.paidAt+86400},{refundId:''}])await assert.rejects(sign(patch));
 const proof=await sign();
 await assert.rejects(resolve({...proof,mac:'0'.repeat(64)}),/Invalid refund proof/);
 await assert.rejects(resolve(await sign({},archiveCase),archiveCase),/conflicting/);
 await assert.rejects(resolve(proof,randomUUID()),/conflicting/);
 await assert.rejects(resolve(await sign({},caseId,()=>Date.now()+120000)),/conflicting/);
 const other={...record,checkoutId:'cs_unmatched'};
 await assert.rejects(resolve(await f.reviewRefund(other,caseId,async()=>({...entry,...other}))),/conflicting/);
 for(const role of ['tw_annual_monitor','authenticated','service_role','anon']){
  await db.exec('set session authorization '+role);
  try{
   await assert.rejects(queue(),/permission denied/);
   await assert.rejects(audit(),/permission denied/);
   await assert.rejects(resolve(proof),/permission denied/);
  }finally{await db.exec('set session authorization postgres');}
 }
 await db.exec("update tw_identity.memberships set status='inactive'");
 await assert.rejects(rows('select public.tw_c2_annual_payment_status($1)',[org]),/Owner required/);
 await db.exec("update tw_identity.memberships set status='active'");
 // Failure after the audit insert must roll back the entire resolution.
 await db.exec('alter table tw_billing_private.annual_late_payment_review_v1 add constraint simulate_failure check(resolution_case is null)');
 await assert.rejects(resolve(proof),/simulate_failure/);
 await db.exec('alter table tw_billing_private.annual_late_payment_review_v1 drop constraint simulate_failure');
 assert.deepEqual(await audit(),[]);
 assert.deepEqual(await f.ok(),held);
 assert.deepEqual(await review(),before);
 console.log('PASS private queue, owner hold, wrong case, partial refund, stale proof, role restrictions and atomic rollback');
 assert.equal(await resolve(proof),caseId);
 assert.equal(await resolve(proof),caseId);
 assert.deepEqual(await audit(),[{case_id:caseId,invoice_id:record.invoiceId,payment_id:record.paymentId}]);
 await assert.rejects(db.exec('delete from tw_billing_private.late_payment_resolutions_v1'),/immutable/);
 await f.notify(paid,true,true,{eventId:'evt_after_resolution'});
 await f.recover();await f.process();
 assert.deepEqual(await queue(),[]);
 assert.deepEqual((await f.ok()).receipts,[]);
 assert.equal(await f.access(),null);
 assert.equal((await f.call(command(before))).status,409);
 const next=await review();
 assert.deepEqual(next,{...before,revision:before.revision+1});
 assert.equal(f.posts(),1);
 console.log('PASS one recorded review, duplicate delivery, preserved estimate, no receipt, access or automatic checkout');
 assert.equal((await f.ok(command(next))).status,'checkout');
 const basePayment=f.attempt('paid');
 await f.notify(basePayment,true,true);
 await f.monitor();await f.process();
 const base=await f.ok(),term=await f.access();
 assert.equal(base.receipts.length,1);
 const second=await late(storage(base));
 assert.equal((await f.call(storage(second.before))).status,409);
 assert.equal((await f.call(command(await review(),base.receipts[0].invoiceId))).status,409);
 await assert.rejects(second.resolve(await second.sign({refundId:entry.refundId})),/unique/);
 assert.deepEqual(await f.ok(),second.held);
 await second.resolve(await second.sign());
 assert.equal((await f.call(storage(second.before))).status,409);
 const after=await f.ok();
 assert.equal(after.paymentReview,undefined);
 assert.deepEqual(after.receipts,base.receipts);
 assert.deepEqual(after.storageReceipts,base.storageReceipts);
 assert.deepEqual(await f.access(),term);
 assert.equal(f.posts(),3);
 assert.equal((await audit()).length,2);
 assert.equal((await f.ok(storage(after))).status,'checkout');
 assert.equal(f.posts(),4);
 console.log('PASS storage hold blocks both starts, excludes reused refund, preserves paid plan and requires a fresh explicit start');
}finally{await f.close();}
