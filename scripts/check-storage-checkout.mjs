// Exercise real pricing, checkout, signed notification, settlement and
// capacity SQL on synthetic organizations and an in-memory provider only.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {ownerFixture} from './annual-owner-fixture.mjs';

const f=await ownerFixture({storage:true});
const {org,db,ok,call}=f;
const review=async body=>{
 const r=await fetch(f.base+'/annual-review',{headers:f.headers,...body?{method:'POST',body:JSON.stringify(body)}:{}});
 assert.equal(r.status,200);
 return r.json();
};
const stored=async(kind,units,extensionId=null)=>{
 const {storageOffer:price,receipts}=await ok();
 return {action:'start',version:price.version,revision:price.revision,amount:price[kind]*units,
  lastInvoice:receipts[0].invoiceId,storage:{kind,units,extensionId}};
};
async function pay(start){
 const previous=await f.access(),posts=f.posts();
 assert.equal((await ok(start)).status,'checkout');
 const status=await ok();
 assert.equal(status.storageOffer,undefined);
 const {pending}=status;
 if(start.storage){
  const {kind,units,extensionId}=start.storage;
  assert.deepEqual(pending.storage,{kind,units,renewal:!!extensionId,baseActive:true});
  assert.equal(pending.plan,undefined);
 }
 assert.equal((await call(start)).status,409);
 const command={action:'check',amount:pending.amount,started:pending.started};
 assert.equal((await ok(command)).status,'resume');
 assert.equal((await ok({...command,action:'resume'})).status,'checkout');
 assert.equal(f.posts(),posts+1);
 const paid=f.attempt('paid');
 await f.notify(paid,false,true);
 assert.equal((await ok(command)).status,'waiting');
 await f.process();
 assert.deepEqual(await f.access(),previous);
 await f.notify(paid,true,true);await f.notify(paid,true,true);
 assert.equal((await ok(command)).status,'processing');
 assert.equal((await f.monitor()).unresolved,0);
 assert.deepEqual(await f.access(),previous);
 await f.process();await f.process();
 const result=await ok();
 assert.equal(result.pending,null);
 assert.equal((await call(start)).status,409);
 return result;
}

try{
 await f.enable();
 const saved=await review({revision:0,version:1,staffSeats:3,additionalDatabaseGb:1,managedStorageTb:0});
 const start={action:'start',version:1,revision:saved.revision,amount:saved.annualMinor,lastInvoice:null};
 assert.equal((await ok()).storageOffer,undefined);
 assert.equal((await call({...start,storage:{kind:'files',units:1,extensionId:null}})).status,409);
 const base=await pay(start);
 const term=await f.access();
 assert.equal(term.staff_seats,3);
 assert.equal(term.database_bytes,2000000000);
 assert.equal(term.file_bytes,1000000000);
 assert.equal(base.storageOffer.remainingDatabase,99999);
 const order=await stored('database',2);
 assert.equal(order.amount,154080);
 assert.equal((await call(order,{TALAWORKS_STORAGE_CHECKOUT_REVIEWED:'false'})).status,400);
 assert.equal((await (await call(undefined,{TALAWORKS_STORAGE_CHECKOUT_REVIEWED:'false'})).json()).storageOffer,undefined);
 for(const patch of [{amount:order.amount+1},{revision:2},{version:2},{lastInvoice:randomUUID()},
  {storage:{...order.storage,extensionId:randomUUID()}},{storage:{...order.storage,units:100000},amount:7704000000}]){
  assert.equal((await call({...order,...patch})).status,409);
 }
 for(const patch of [{kind:'other'},{units:0},{units:1.5},{units:100001},{staffSeats:1}]){
  assert.equal((await call({...order,storage:{...order.storage,...patch}})).status,400);
 }
 assert.equal(f.posts(),1);
 const fields={...order,action:'storage',type:'talaworks.annual.owner.v1',organizationId:org,principalId:f.user,
  invoice:randomUUID(),issued:Math.floor(Date.now()/1000)};
 await assert.rejects(f.step(f.sign(fields),{...f.privateEnv,TALAWORKS_STORAGE_CHECKOUT_REVIEWED:'false'}));
 for(const patch of [{principalId:randomUUID()},{amount:1},{revision:2},{version:2},{lastInvoice:null},
  {storage:{...order.storage,extensionId:randomUUID()}},{storage:{...order.storage,units:100000},amount:7704000000}]){
  await assert.rejects(f.step(f.sign({...fields,...patch})));
 }
 const first=await pay(order);
 await assert.rejects(f.step(f.sign({...fields,invoice:randomUUID()})));
 assert.deepEqual(first.receipts,base.receipts);
 assert.equal(first.storageReceipts.length,1);
 assert.equal(first.storageReceipts[0].amount,154080);
 const extension=first.storageExtensions[0];
 assert.equal(extension.units,2);
 assert.equal(extension.kind,'database');
 assert.deepEqual(await f.access(),{...term,database_bytes:4000000000});
 assert.equal((await call(await stored('files',2,extension.extensionId))).status,409);
 assert.equal((await call(await stored('database',1,extension.extensionId))).status,409);
 const renewed=await pay(await stored('database',2,extension.extensionId));
 assert.equal(renewed.storageExtensions.length,1);
 const later=renewed.storageExtensions[0];
 assert.equal(later.extensionId,extension.extensionId);
 assert.equal(renewed.storageReceipts.length,2);
 assert.equal(Date.parse(renewed.storageReceipts[0].startsAt),Date.parse(extension.endsAt));
 assert.ok(Date.parse(later.endsAt)>Date.parse(extension.endsAt));
 assert.deepEqual(await f.access(),{...term,database_bytes:4000000000});
 const plusFile=await pay(await stored('files',1));
 assert.equal(plusFile.storageExtensions.length,2);
 assert.equal(plusFile.storageReceipts.length,3);
 assert.deepEqual(plusFile.receipts,base.receipts);
 assert.deepEqual(await f.access(),{...term,database_bytes:4000000000,file_bytes:1001000000000});
 assert.deepEqual(await review(),saved);
 assert.equal(f.posts(),4);
 const next=await pay({...start,lastInvoice:base.receipts[0].invoiceId});
 assert.equal(next.receipts.length,2);
 assert.deepEqual(next.storageExtensions,plusFile.storageExtensions);
 assert.deepEqual(next.storageReceipts,plusFile.storageReceipts);
 const extended=await f.access();
 assert.ok(Date.parse(extended.ends_at)>Date.parse(term.ends_at));
 assert.equal(extended.staff_seats,3);
 assert.equal(extended.database_bytes,4000000000);
 assert.equal(extended.file_bytes,1001000000000);
 const at=async instant=>(await db.query('select * from tw_billing_private.storage_capacity_v1($1,$2)',[org,instant])).rows[0];
 const file=next.storageExtensions.find(t=>t.kind==='files');
 assert.equal((await at(file.endsAt)).extra_tb,0);
 assert.equal((await at(extension.endsAt)).extra_db,3);
 assert.equal(await at(extended.ends_at),undefined);
 console.log('PASS active owner, separate GB and TB purchases, fixed-quantity early renewal, exact capacity, replay and independent expiry');

 // Recovery must credit a storage order as storage, never as another base year.
 await db.exec(f.sql('annual-expiry-review'));
 await db.exec(f.sql('annual-notification-recovery'));
 const lost=await stored('database',1);
 f.interruptNext('POST');
 assert.equal((await call(lost)).status,503);
 assert.equal((await ok()).pending.state,'checking');
 const paid=f.attempt('paid');
 await f.notify(paid,true,true);
 assert.equal((await f.recover()).unresolved,0);
 assert.deepEqual(await f.access(),extended);
 await f.process();await f.process();
 assert.deepEqual(await f.access(),{...extended,database_bytes:5000000000});
 assert.deepEqual((await ok()).receipts,next.receipts);
 assert.equal((await ok()).storageReceipts.length,4);
 assert.equal(f.posts(),6);
 console.log('PASS interrupted storage checkout and repeated settlement add the purchased capacity exactly once');

 // Model a base pause by removing the active entitlement in this disposable
 // fixture. The pending order and original receipts must remain available.
 const paused=await stored('files',1);
 assert.equal((await ok(paused)).status,'checkout');
 const before=await ok();
 const notice=f.attempt('paid');
 await f.notify(notice,true,true);
 await f.monitor();
 await db.query('delete from tw_billing_private.organization_entitlement where org_id=$1',[org]);
 await f.process();
 const state=await ok();
 assert.equal(state.checkoutAvailable,false);
 assert.equal(state.storageOffer,undefined);
 assert.equal((await call({action:'resume',amount:paused.amount,started:before.pending.started})).status,503);
 assert.deepEqual(state.pending,{...before.pending,storage:{...before.pending.storage,baseActive:false}});
 assert.deepEqual(state.storageReceipts,before.storageReceipts);
 assert.equal(await f.access(),null);
 console.log('PASS paused base blocks storage activation and resume while retaining pending payment and receipts');
}finally{await f.close();}
