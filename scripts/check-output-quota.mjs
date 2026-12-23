// A separate empty PostgreSQL cluster with the repository's file policy enabled.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {install as cleanup,setup,simulatedProvider} from './check-output-cleanup.mjs';
import {install as multipart,start} from './check-output-multipart.mjs';
import {install as inspection,pending as uncertain,inspector} from './check-output-inspection.mjs';
import {pending as unused} from './check-output-unused.mjs';
import {prepared,checkSuccessiveExpiry} from './check-output-renewal.mjs';

const core='hosted-organization-database-quota-13d17',ledger='hosted-canonical-ledger-13d10g';
const files='hosted-paid-file-quota-admission-13d20h',atomic='hosted-atomic-removal-finalization-13d20f';
const tables=['group_applicants','group_attachment_plans','group_grants','group_intake_settings',
 'invitations','attachment_rule_versions','multipart_upload_parts','organizations','memberships','groups','intake_rule_versions','data_submissions',
 'data_case_events','data_case_workflow','audit','approval_output_rule_versions','approval_output_drafts',
 'approval_output_reservations','approval_output_releases','attachment_destinations','attachment_reservations',
 'attachment_transfer_attempts','committed_attachments','byos_destination_bindings','managed_destination_bindings',
 'multipart_upload_sessions','storage_attempts_v2','storage_dispatch_v2','storage_object_identity_v2',
 'storage_recovery_jobs_v2','storage_removal_jobs_v3','storage_destination_budget_v2'];

async function install(ctx,options){
 const {db,read,section,sql}=ctx;
 await cleanup(ctx,options);
 await multipart(ctx);
 const key=await inspection(ctx,options);
 const ddl=sql(core)+'\n'+sql(atomic);
 const triggers=tables.map(name=>{
  const line=ddl.split('\n').find(x=>x.startsWith('CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.'+name+' '));
  assert.ok(line,'Missing quota trigger for '+name);
  return line;
 });
 await db.exec([
  read('../tests/output-quota-fixture.sql'),
  section(ledger,'CREATE ROLE tw_storage_v2_registry_owner','CREATE FUNCTION tw_identity.storage_deny_history_change_v2'),
  // Hosted postgres holds an ADMIN-only membership from the platform.
  options?.separateOwner?`set role review_bootstrap;
   grant tw_storage_v2_registry_owner to postgres with admin true, inherit false, set false;
   reset role;`:'',
  section(ledger,'CREATE TRIGGER storage_registry_immutable_v2','CREATE TRIGGER storage_history_no_truncate_1_v2'),
  section(ledger,'GRANT USAGE ON SCHEMA tw_identity TO tw_storage_v2_registry_owner','DO $invariants$'),
  section(core,'CREATE TABLE tw_identity.organization_database_quota_v1','REVOKE ALL ON TABLE tw_identity.organization_database_quota_v1'),
  section(core,'CREATE FUNCTION tw_identity.database_quota_row_bytes_v1','REVOKE ALL ON FUNCTION tw_identity.database_quota_scope_v1'),
  section(atomic,'CREATE OR REPLACE FUNCTION tw_identity.database_quota_scope_v1','CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1'),
  ...['attempt','case'].map((kind,i)=>section(i?'hosted-case-completion-paid-term-13d20c':'hosted-checkout-completion-reserve-13d20b',
   'CREATE TABLE tw_identity.database_'+kind+'_completion_v1','REVOKE ALL ON TABLE tw_identity.database_'+kind+'_completion_v1')),
  section('hosted-paid-data-only-admission-13d20g','CREATE FUNCTION tw_billing_private.paid_database_term_matches_v2','REVOKE ALL ON FUNCTION tw_billing_private.paid_database_term_matches_v2'),
  section(files,'ALTER TABLE tw_identity.organization_database_quota_v1 ADD COLUMN policy_mode','REVOKE ALL ON FUNCTION tw_billing_private.paid_managed_bytes_v3'),
  section(files,'CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1','DROP TRIGGER quota_data_only_activation_v2'),
  section(files,'CREATE TRIGGER quota_data_only_activation_v2','REVOKE ALL ON FUNCTION tw_identity.enable_paid_file_quota_v3'),
  ...triggers
 ].join('\n'));
 return key;
}

export async function seedTerm({query},org){
 const invoice=randomUUID();
 await query('insert into tw_billing_private.organization_entitlement values($1,$2)',[org,invoice]);
 await query(`insert into tw_billing_private.organization_invoices values($1,$2,1,0,now()-interval '1 day',
  now()-interval '1 day'+interval '12 months','fixture',1,'fixture')`,[invoice,org]);
 await query("insert into tw_billing_private.organization_payment_receipts values($1,'synthetic','fixture','fixture',1)",[invoice]);
 await query("insert into tw_billing_private.organization_checkout_binding values($1,'synthetic','fixture')",[invoice]);
 return invoice;
}

async function enroll({query},{org,group,destination,slot}){
 await seedTerm({query},org);
 await query('insert into tw_identity.managed_destination_bindings values($1)',[destination]);
 await query('insert into tw_identity.storage_destination_budget_v2 values($1,4,33554432)',[destination]);
 await query('update tw_identity.organization_database_quota_v1 set additional_gb=0 where org_id=$1',[org]);
 await query('select tw_identity.enable_paid_file_quota_v3($1)',[org]);
 await query(`insert into tw_identity.attachment_reservations(destination_id,expected_bytes,org_id,group_id,object_id,slot_id)
  values($1,10,$2,$3,gen_random_uuid(),$4)`,[destination,org,group,slot]);
}

const remaining=(ctx,f)=>ctx.one('select remaining_bytes::int v from tw_identity.database_attempt_completion_v1 where attempt_id=$1',[f.c.attemptId]);

export {install,audit,remaining,metered,tables,withHeadroom};
export function quotaFixture(base){
 const ctx={...base,fixture:options=>base.fixture({...options,enroll:scope=>enroll(base,scope)})};
 return {ctx,begin:()=>start(ctx,setup)};
}
export async function checkOutputQuota(base){
 const key=await install(base);
 const {ctx,begin}=quotaFixture(base);
 await ctx.db.exec('begin');
 try{
  const before=await unused(ctx,begin);
  await before.cancel();
  const hold=await remaining(ctx,before);
  assert.ok(hold>0);
  console.log('PASS reproduced pre-correction cancellation reserve in rolled-back fixture',hold);
 }finally{await ctx.db.exec('rollback');}
 const candidate=ctx.sql('d2-output-quota-candidate');
 await assert.rejects(ctx.db.exec(candidate),/Inactive output quota/);
 await ctx.db.exec('rollback;update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false,staff_output_transfers_enabled=false');
 await ctx.db.exec('alter table tw_identity.storage_attempts_v2 disable trigger zz_database_quota_v1');
 await assert.rejects(ctx.db.exec(candidate),/Output quota baseline mismatch/);
 await ctx.db.exec('rollback;alter table tw_identity.storage_attempts_v2 enable trigger zz_database_quota_v1');
 await ctx.db.exec(candidate);
 console.log('PASS quota installation requires an inactive baseline and enabled accounting triggers');
 await ctx.db.exec('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true,staff_output_transfers_enabled=true');
 await checkCancellation(ctx,begin);
 await checkRollback(ctx,begin);
 await checkAdmission(ctx,begin);
 await checkInspection(ctx,begin,key);
 await checkRepeat(ctx,begin);
 await checkRenewals(ctx);
 const repeated=await checkSuccessiveExpiry(ctx,setup);
 assert.equal((await audit(ctx,repeated)).attempts,0);
 await checkPublication(ctx,begin);
 await checkRace(ctx,begin);
}

// Independently derive ownership and UTF-8 row lengths. Never call the
// trigger's scope or size functions when computing the expected totals.
function owner(table){
 if(table==='organizations')return 't.id';
 if(['managed_destination_bindings','byos_destination_bindings','storage_destination_budget_v2','storage_object_identity_v2'].includes(table))
  return '(select org_id from tw_identity.attachment_destinations where id=t.destination_id)';
 if(['attachment_transfer_attempts','committed_attachments'].includes(table))
  return '(select org_id from tw_identity.attachment_reservations where id=t.reservation_id)';
 if(table==='multipart_upload_parts')
  return '(select s.org_id from tw_identity.multipart_upload_sessions m join tw_identity.data_submissions s on s.id=m.submission_id where m.id=t.session_id)';
 if(['storage_dispatch_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3'].includes(table))
  return '(select s.org_id from tw_identity.storage_attempts_v2 a join tw_identity.data_submissions s on s.id=a.submission_id where a.attempt_id=t.attempt_id)';
 if(['approval_output_drafts','approval_output_releases','data_case_workflow','data_case_events','storage_attempts_v2','multipart_upload_sessions'].includes(table))
  return '(select org_id from tw_identity.data_submissions where id=t.submission_id)';
 if(['approval_output_reservations','output_unused_claims_v4','output_inspection_requests_v4'].includes(table)){
  const draft=table==='approval_output_reservations'?'t.draft_id':'(select draft_id from tw_identity.approval_output_reservations where id=t.reservation_id)';
  return '(select s.org_id from tw_identity.data_submissions s join tw_identity.approval_output_drafts d on d.submission_id=s.id where d.id='+draft+')';
 }
 return 't.org_id';
}
const metered=[...tables,'output_unused_claims_v4','output_inspection_requests_v4'];
const allRows=metered.map(name=>`select ${owner(name)} org,octet_length(convert_to(to_jsonb(t)::text,'UTF8')) bytes
 from tw_identity.${name} t`).join(' union all ');
async function audit(ctx,f,offset=0){
 const result=await ctx.one(`with rows as (${allRows})
  select jsonb_build_object('used',used_bytes,'counted',(select sum(bytes) from rows where org=q.org_id),
   'reserved',reserved_bytes,'attempts',(select coalesce(sum(remaining_bytes),0) from tw_identity.database_attempt_completion_v1 where org_id=q.org_id),
   'cases',(select coalesce(sum(remaining_bytes),0) from tw_identity.database_case_completion_v1 where org_id=q.org_id))
  v from tw_identity.organization_database_quota_v1 q where org_id=$1 and enforcement_enabled and policy_mode='files'`,[f.org]);
 assert.equal(result.used,result.counted+offset,'logical bytes differ from stored records');
 assert.equal(result.reserved,result.attempts+result.cases,'completion counters diverged');
 assert.ok(result.cases>0);
 return result;
}

// As in the pilot race fixture, account for an explicit, reversible offset
// instead of generating a gigabyte of unrelated records.
async function withHeadroom(ctx,f,available,run){
 const offset=await ctx.one('select (limit_bytes-used_bytes-reserved_bytes-$2)::int v from tw_identity.organization_database_quota_v1 where org_id=$1',[f.org,available]);
 const adjust=n=>ctx.query('update tw_identity.organization_database_quota_v1 set used_bytes=used_bytes+$2 where org_id=$1',[f.org,n]);
 assert.ok(offset>0);
 await adjust(offset);
 try{await run(offset);await audit(ctx,f,offset);}
 finally{await adjust(-offset);}
 await audit(ctx,f);
}
const full=(ctx,f,run)=>withHeadroom(ctx,f,0,run);
const expire=(ctx,f)=>ctx.query("update tw_billing_private.organization_invoices set period_end=now()-interval '1 minute' where org_id=$1",[f.org]);

async function checkCancellation(ctx,begin){
 for(const kind of ['single','multipart']){
  const f=await unused(ctx,begin,kind);
  const initial=await audit(ctx,f);
  assert.equal(initial.attempts,await remaining(ctx,f));
  assert.ok(initial.attempts>0);
  await expire(ctx,f);
  await full(ctx,f,async offset=>{
   const receipt=await f.cancel();
   assert.equal(await remaining(ctx,f),0);
   const after=await audit(ctx,f,offset);
   assert.ok(after.used>initial.used+offset);
   assert.equal(after.reserved,initial.cases);
   assert.equal(await f.charge(),f.before);
   assert.deepEqual(await f.cancel(),receipt);
   assert.deepEqual(await audit(ctx,f,offset),after);
  });
  await assert.rejects(f.replace({rev:3}),/subscription required/);
  await assert.rejects(ctx.query(`insert into tw_identity.audit(actor_id,org_id,event,target_id)
   values($1,$2,'output_replacement_cancelled',$3)`,[f.author,f.org,f.submission]),/subscription required/);
  console.log('PASS expired term and full quota allow unused cancellation exactly once',kind);
 }
}

async function checkAdmission(ctx,begin){
 const other=await begin(),f=await begin(),isolated=await audit(ctx,other);
 await ctx.act(f.author);
 const before=await audit(ctx,f);
 await full(ctx,f,async()=>assert.rejects(f.replace(),/database capacity unavailable/));
 assert.deepEqual(await audit(ctx,f),before);
 const r=await f.replace(),reserved=await audit(ctx,f);
 await withHeadroom(ctx,f,4000,()=>assert.rejects(f.upload.claim(r.reservationId,2),/database capacity unavailable/));
 assert.deepEqual(await audit(ctx,f),reserved);
 const claim=await f.upload.claim(r.reservationId,2);
 assert.equal((await audit(ctx,f)).attempts,await remaining(ctx,{c:claim}));
 assert.deepEqual(await audit(ctx,other),isolated);
 console.log('PASS quota blocks new reservations and unfunded claims with exact rollback and organization isolation');
}

async function checkInspection(ctx,begin,key){
 const f=await uncertain(ctx,begin);
 const initial=await audit(ctx,f);
 await expire(ctx,f);
 await full(ctx,f,async offset=>{
  const job=await f.request();
  const requested=await audit(ctx,f,offset);
  assert.ok(requested.used>initial.used+offset);
  assert.equal(initial.used+initial.attempts+offset,requested.used+requested.attempts);
  assert.equal(await f.approveInspection(job),job);
  const client=inspector(ctx,f,key,'lost reply');
  assert.deepEqual(await client.recover(job),{status:'observed-held'});
  const observed=await audit(ctx,f,offset);
  assert.equal(observed.cases,initial.cases);
  assert.equal(observed.used+observed.attempts,requested.used+requested.attempts);
  assert.equal(observed.attempts,await remaining(ctx,f));
  assert.ok(observed.attempts>0&&observed.attempts<requested.attempts);
  assert.equal(await f.charge(),f.held);
  assert.deepEqual(await client.recover(job),{status:'observed-held'});
  assert.deepEqual(await audit(ctx,f,offset),observed);
 });
 console.log('PASS uncertain inspection spends only recorded growth from its own hold and keeps the remaining reserve');
}

async function checkRenewals(ctx){
 const f=await prepared(ctx,setup),before=await audit(ctx,f);
 const key=randomUUID();
 await full(ctx,f,async()=>assert.rejects(f.renew({key}),/database capacity unavailable/));
 assert.equal((await f.history()).renewals,null);
 assert.deepEqual(await audit(ctx,f),before);
 const receipt=await f.renew({key});
 const after=await audit(ctx,f);
 assert.ok(after.used>before.used);
 assert.equal(after.reserved,before.reserved);
 assert.deepEqual(await f.renew({key}),receipt);
 assert.deepEqual(await audit(ctx,f),after);
 console.log('PASS renewed approval history is metered, capacity limited and replay safe');
}

async function checkPublication(ctx,begin){
 const f=await unused(ctx,begin);
 const initial=await audit(ctx,f);
 await expire(ctx,f);
 await f.upload.write(f.c,'version2');
 const stored=await audit(ctx,f);
 assert.ok(stored.attempts>0&&stored.attempts<initial.attempts);
 await f.upload.publish(f.c,'version2');
 assert.equal((await audit(ctx,f)).attempts,0);
 assert.equal(await f.charge(),f.held);
 await full(ctx,f,async offset=>{
  const job=await f.request(f.author);
  await f.approveJob(f.approver,job);
  const target=await f.spend(job),provider=simulatedProvider(f);
  const proof=await provider.remove(target,new AbortController().signal);
  assert.equal(proof.status,'observed');
  await f.record(job,target.dispatchId,proof.digest,true);
  const done=await audit(ctx,f,offset);
  assert.equal(done.attempts,0);
  assert.equal(await f.charge(),f.c.expectedBytes+10);
  await f.record(job,target.dispatchId,proof.digest,true);
  assert.deepEqual(await audit(ctx,f,offset),done);
 });
 console.log('PASS multipart publication closes the attempt reserve and verified cleanup releases only original file bytes');
}

async function checkRace(ctx,begin){
 const f=await unused(ctx,begin);
 const {winner,result}=await ctx.overlap(ctx.db,f.author,()=>f.cancel(),peer=>f.peerCancel(peer));
 assert.ifError(result.error);
 assert.deepEqual(result.value,winner);
 assert.equal((await audit(ctx,f)).attempts,0);
 assert.equal((await f.state()).receipts,1);
 const g=await unused(ctx,begin);
 const race=await ctx.overlap(ctx.db,g.author,()=>g.firstDispatch(),peer=>g.peerCancel(peer));
 assert.equal(race.result.error?.code,'40001');
 assert.equal((await audit(ctx,g)).attempts,await remaining(ctx,g));
 assert.ok(await remaining(ctx,g)>0);
 assert.equal(await g.charge(),g.held);
 console.log('PASS overlapping cancellations settle once and a winning first dispatch keeps its completion hold');
}

async function checkRollback(ctx,begin){
 const f=await unused(ctx,begin);
 const original=await audit(ctx,f);
 await expire(ctx,f);
 await ctx.db.exec('begin;savepoint outer_request');
 try{
  await ctx.db.exec('set session authorization authenticator;set role authenticated');
  await f.call();
  await ctx.db.exec('reset role;reset session authorization');
  assert.equal((await audit(ctx,f)).attempts,0);
  await ctx.db.exec('rollback to outer_request');
  assert.deepEqual(await audit(ctx,f),original);
  assert.equal((await f.state()).receipts,0);
  assert.equal(await f.charge(),f.held);
 }finally{await ctx.db.exec('rollback');}
 console.log('PASS rolling back an unused cancellation restores receipt, bytes, reserve and file charge');
}

async function checkRepeat(ctx,begin){
 const f=await uncertain(ctx,begin);
 // Model an earlier request without shortening the actual approval window.
 const table='tw_identity.output_inspection_requests_v4';
 await ctx.db.exec("alter table "+table+" alter requested_at set default clock_timestamp()-interval '6 minutes'");
 let first;
 try{first=await f.request();}
 finally{await ctx.db.exec('alter table '+table+' alter requested_at set default clock_timestamp()');}
 assert.equal(await f.status(first),'expired-held');
 const before=await audit(ctx,f);
 await full(ctx,f,async()=>assert.rejects(f.request(),/database capacity unavailable/));
 assert.deepEqual(await audit(ctx,f),before);
 const second=await f.request();
 assert.notEqual(first,second);
 const after=await audit(ctx,f);
 assert.ok(after.used>before.used);
 assert.equal(after.attempts,before.attempts);
 assert.equal(await f.request(),second);
 assert.deepEqual(await audit(ctx,f),after);
 console.log('PASS repeat inspection requires headroom and cannot drain the original completion reserve');
}
