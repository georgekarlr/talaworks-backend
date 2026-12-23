import assert from 'node:assert/strict';
import {recoverFrozenCharge,verifyFrozenCharge} from '../src/workflow/workflow-frozen-cleanup.ts';

// Interleave two workers at the provider boundary. The PGlite connection
// serializes SQL. Only the independent PostgreSQL runner tests row waits.
export async function checkFrozenCleanup(db,row,r,binding,signal){
 await db.exec('select admission_test.as_actor(1); update tw_identity.data_intake_gate set workflow_frozen_cleanup_enabled=true where singleton;');
 const {id,revision}=await row('select d.id,v.revision from tw_identity.workflow_owner_deletions d join tw_identity.workflow_visits v on d.visit_id=v.id');
 const review=async()=>({deletionId:id,reservationId:r.id,checkId:(await row('select admission_test.review_frozen() as id')).id});
 const charge=async()=>Number((await row('select tw_identity.destination_charged_bytes($1) as n',[r.destination_id])).n);
 const calls=[];
 const settle=async(t,lookup=false)=>(await row('select tw_identity.workflow_settle_frozen_absence($1,$2) as result',[JSON.stringify(t),lookup])).result;
 const repo={
  async target(q){return (await row('select tw_identity.workflow_frozen_target($1,$2,$3) as target',[id,q.checkId,q.reservationId])).target;},
  async settle(t){calls.push(t);return settle(t);}
 };
 const hold=(rev,action)=>row("select tw_identity.workflow_retention_command($1,$2,$3,$4,$5,$6,'Review',null,gen_random_uuid(),true)",
  [r.org_id,r.group_id,r.visit_id,revision,rev,action]);
 const job=await review();
 await assert.rejects(verifyFrozenCharge(repo,binding,job,signal),/UNCONFIRMED/);
 assert.equal(calls.length,0);
 assert.equal(await charge(),6);
 // A late hold invalidates the target even if a positive read is in flight.
 const entered=Promise.withResolvers(),resume=Promise.withResolvers();
 const paused={...binding,store:{...binding.store,async verifyAbsent(ref,s){
  entered.resolve();await resume.promise;return binding.store.verifyAbsent(ref,s);
 }}};
 binding.store.simulateRemoval();
 const stale=verifyFrozenCharge(repo,paused,job,signal);
 await entered.promise;
 await hold(2,'hold');
 await db.exec('savepoint pending_hold');
 resume.resolve();
 await assert.rejects(stale,/UNCONFIRMED/);
 await db.exec('rollback to pending_hold; release pending_hold');
 assert.equal(calls.length,1);
 assert.equal(await charge(),6);
 await hold(3,'release_hold');
 const fresh=await review();
 const both=Promise.withResolvers();
 let reads=0;
 const concurrent={...binding,store:{...binding.store,async verifyAbsent(ref,s){
  if(++reads===2)both.resolve();
  await both.promise;
  return binding.store.verifyAbsent(ref,s);
 }}};
 const lost={...repo,async settle(t){await repo.settle(t);throw Error('Lost confirmation');}};
 const results=await Promise.allSettled([verifyFrozenCharge(lost,concurrent,fresh,signal),verifyFrozenCharge(repo,concurrent,fresh,signal)]);
 assert.equal(results[0].status,'rejected');
 assert.equal(results[1].status,'fulfilled');
 assert.equal(reads,2);
 assert.equal(calls.length,3);
 assert.deepEqual(calls[1],calls[2]);
 const restarted={async lookup(q){
  return (await row('select tw_identity.workflow_frozen_receipt($1,$2,$3) as result',[q.deletionId,q.checkId,q.reservationId])).result;
 }};
 const durableJob=JSON.parse(JSON.stringify(fresh));
 calls.length=0;
 assert.deepEqual(await recoverFrozenCharge(restarted,durableJob,signal),results[1].value);
 assert.equal(calls.length,0);
 assert.equal(reads,2);
 const verify=async()=> (await row('select tw_identity.workflow_verify_frozen_inventory($1,$2) as result',[id,fresh.checkId])).result;
 const inventory=await verify();
 assert.equal(inventory.files,1);
 assert.deepEqual(await verify(),inventory);
 const {history}=await row('select tw_identity.workflow_retention_history($1,$2,$3,4,null,5) as history',[r.org_id,r.group_id,r.visit_id]);
 assert.deepEqual(history.fileReview,inventory);
 assert.equal(history.pending,true);
 assert.equal((await row("select count(*)::int as n from tw_identity.audit where event='workflow_frozen_inventory_verified'")).n,1);
 console.log('PASS receipt recovered with job IDs alone, one verified file and record still frozen');
 assert.equal(await charge(),0);
 assert.equal((await row("select count(*)::int as n from tw_identity.audit where event='workflow_frozen_charge_released'")).n,1);
 console.log('PASS frozen charge held during a late hold, overlapping absence checks, one release and recovered confirmation');
 await db.exec('update tw_identity.data_intake_gate set workflow_test_erasure_enabled=true where singleton');
 const final=await review();
 const erase=async()=> (await row('select tw_identity.workflow_test_erase($1,$2,$3,$4,true) as receipt',
  [r.org_id,r.group_id,id,final.checkId])).receipt;
 const receipt=await erase();
 assert.deepEqual(await erase(),receipt);
 assert.deepEqual(Object.keys(receipt).sort(),['erasedAt','files','reference']);
 assert.equal(receipt.files,1);
 assert.equal((await row('select count(*)::int as n from tw_identity.workflow_visits where id=$1',[r.visit_id])).n,0);
 assert.equal((await row('select count(*)::int as n from tw_identity.workflow_decision_notices where application_id=$1',[r.application_id])).n,1);
 assert.equal(await charge(),0);
 assert.equal(reads,2);
 console.log('PASS simulated file removal through scoped record erasure, exact receipt replay and preserved receiving decision');
}
