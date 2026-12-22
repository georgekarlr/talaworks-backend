// Hosted policy compatibility in a disposable loopback cluster. No external database connection.
import assert from 'node:assert/strict';
import {install,quotaFixture,audit,metered,tables,withHeadroom} from './check-output-quota.mjs';
import {changes,gates,migration,snapshot,refused} from './check-output-upgrade.mjs';

export {installCurrent,capture,preflight,open};

async function installCurrent(ctx){
 const {db,section,sql,read}=ctx;
 await install(ctx,{baselineOnly:true,separateOwner:true});
 const storage='independent-storage';
 await db.exec([
  'begin;',read('../tests/output-hosted-fixture.sql'),
  section(storage,'CREATE TABLE tw_billing_private.storage_terms_v1','CREATE TRIGGER immutable_storage_terms'),
  section(storage,'CREATE OR REPLACE FUNCTION tw_billing_private.annual_coverage_v2','CREATE OR REPLACE FUNCTION tw_billing_private.next_annual_start_v2'),
  section('annual-renewals','CREATE OR REPLACE FUNCTION tw_billing_private.paid_database_term_matches_v2','CREATE OR REPLACE FUNCTION tw_billing_private.paid_managed_bytes_v3'),
  section(storage,'CREATE FUNCTION tw_billing_private.storage_capacity_v1','CREATE FUNCTION tw_billing_private.storage_schedule_v1'),
  section(storage,'CREATE OR REPLACE FUNCTION tw_billing_private.paid_managed_bytes_v3','CREATE OR REPLACE FUNCTION tw_billing_private.current_organization_entitlement'),
  sql(storage).slice(sql(storage).indexOf('CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1()')),
  sql('managed-admission'),'commit;'
 ].join('\n'));
}

const preflight=ctx=>ctx.query(ctx.sql('d2-output-hosted-preflight')).then(rows=>rows[0]);
const open=['attachment_planning_enabled','enabled','processing_enabled'];

async function capture(ctx,names){
 const core=await snapshot(ctx,names);
 const roles=await ctx.query(`select rolname,rolsuper,rolcreaterole,rolcreatedb,rolcanlogin,rolbypassrls
  from pg_roles order by rolname`);
 const grants=await ctx.query(`select roleid,member,grantor,admin_option,inherit_option,set_option
  from pg_auth_members order by roleid,member,grantor`);
 const billing=await ctx.query(`select p.oid::regprocedure::text name,md5(pg_get_functiondef(p.oid)) digest,p.proacl::text acl
  from pg_proc p where pronamespace='tw_billing_private'::regnamespace order by 1`);
 const constraints=await ctx.query(`select conrelid::regclass::text relation,conname,pg_get_constraintdef(oid) definition,convalidated
  from pg_constraint where connamespace='tw_identity'::regnamespace order by 1,2`);
 const terms=await ctx.query(`select md5(jsonb_agg(to_jsonb(i) order by invoice_id)::text) invoices
  from tw_billing_private.organization_invoices i`);
 return {core,roles,grants,billing,constraints,terms};
}

async function proveAccess(ctx,draft,released,page,list){
 await ctx.db.exec('begin');
 try{
  await gates(ctx,true);
  await ctx.act(draft.author);
  assert.deepEqual(await draft.page(),page);
  await ctx.act(released.applicant);
  assert.deepEqual(await released.list(),list);
  await ctx.act(draft.applicant);
  await assert.rejects(released.list(),/denied|unavailable/i);
 }finally{await ctx.db.exec('rollback');}
}

async function checkCapacity(ctx,f){
 const {query,act,db}=ctx;
 await act(f.author);
 await withHeadroom(ctx,f,0,async()=>{
  await assert.rejects(f.replace(),/database capacity unavailable/);
  await db.exec('begin');
  try{
   // Give the synthetic organization one independent database unit.
   await query(`insert into tw_billing_private.storage_terms_v1
    select invoice_id,org_id,gen_random_uuid(),'database',1,now()-interval '1 minute',now()+interval '1 day'
    from tw_billing_private.organization_invoices where org_id=$1`,[f.org]);
   assert.ok((await f.replace()).reservationId);
  }finally{await db.exec('rollback');}
  await assert.rejects(f.replace(),/database capacity unavailable/);
 });
 console.log('PASS the upgraded meter honors an active extension and refuses the same growth without it');
}

export async function checkHostedRecovery(base){
 await installCurrent(base);
 const {ctx,begin}=quotaFixture(base),{db}=ctx;
 await db.fork('review_data');
 const draft=await begin(),page=await draft.page(),released=await begin();
 await ctx.act(released.approver);
 await released.approve(2);
 await ctx.act(released.applicant);
 const list=await released.list();
 assert.deepEqual(list.items.map(i=>i.attachmentId),[released.previous.attachmentId]);
 await gates(ctx,false);
 // Fixture functions start with PostgreSQL defaults. Match the private
 // callable boundary before dropping setup privileges and reconnecting.
 await db.exec(`revoke execute on all functions in schema tw_identity,tw_billing_private from public;
  update tw_identity.data_intake_gate set enabled=true,processing_enabled=true,attachment_planning_enabled=true;
  alter role postgres nosuperuser`);
 await db.fork('review_empty','postgres');
 await gates(ctx,false);
 await db.exec(`revoke execute on all functions in schema tw_identity,tw_billing_private from public;
  update tw_identity.data_intake_gate set enabled=true,processing_enabled=true,attachment_planning_enabled=true`);
 const empty=migration(ctx,changes);
 assert.equal((await preflight(ctx)).populated_review_required,false);
 await refused(ctx,tables,empty,/Closed hosted workflow gates/);
 await gates(ctx,false);
 await db.exec(empty);
 assert.equal(await ctx.one("select count(*)::int v from pg_trigger where tgname='zz_database_quota_v1' and tgenabled='O'"),34);
 console.log('PASS the empty installation refuses active workflows and installs all 34 meters in a closed copy');
 await db.fork('review_restricted','review_data');
 const full=migration(ctx,changes,'before_replacement');
 const expected={restricted_owner:true,roles_present:true,function_drift:[],gate_inventory:true,
  open_gates:open,meter_inventory:true,managed_guards:true,constraints_present:true,inspection_key_present:false,
  recovery_history:false,unfinished_removal:false,populated_review_required:true,prior_install:false};
 assert.deepEqual(await preflight(ctx),expected);
 await refused(ctx,tables,full,/open gate/);
 console.log('PASS a restricted owner reproduces the hosted baseline and the three open switches prevent upgrade');
 await gates(ctx,false);
 await db.exec('alter table tw_identity.data_intake_gate rename column byos_enabled to other_enabled');
 assert.equal((await preflight(ctx)).gate_inventory,false);
 await refused(ctx,tables,full,/Closed hosted workflow gates/);
 await db.exec('alter table tw_identity.data_intake_gate rename column other_enabled to byos_enabled');
 await db.exec('alter table tw_identity.storage_attempts_v2 disable trigger zzz_managed_admission_v1');
 assert.equal((await preflight(ctx)).managed_guards,false);
 await refused(ctx,tables,full,/Independent storage baseline mismatch/);
 await db.exec('alter table tw_identity.storage_attempts_v2 enable trigger zzz_managed_admission_v1');
 console.log('PASS equal-sized gate substitution and a missing managed admission guard fail closed');
 await db.exec('grant execute on function tw_identity.account_database_quota_v1() to authenticated');
 assert.deepEqual((await preflight(ctx)).function_drift,['tw_identity.account_database_quota_v1()']);
 await refused(ctx,tables,full,/Independent storage baseline mismatch/);
 await db.exec('revoke execute on function tw_identity.account_database_quota_v1() from authenticated');
 const original=await capture(ctx,tables);
 const recoverBefore=await db.checkpoint();
 await ctx.query("update tw_billing_private.organization_invoices set period_start=now()-interval '2 years',period_end=now()-interval '1 year' where org_id=$1",[draft.org]);
 await refused(ctx,tables,full,/exceeds available capacity/);
 await recoverBefore();
 assert.deepEqual(await capture(ctx,tables),original);
 assert.deepEqual(await preflight(ctx),{...expected,open_gates:[]});
 await proveAccess(ctx,draft,released,page,list);
 console.log('PASS missing active coverage blocks upgrade and a cold restore recovers the original draft and release');
 await refused(ctx,tables,migration(ctx,changes,'before_replacement','select 1/0;'),/division by zero/);
 await db.exec(full);
 for(const f of [draft,released])await audit(ctx,f);
 const after=await capture(ctx,metered);
 for(const key of ['roles','grants','billing'])assert.deepEqual(after[key],original[key]);
 assert.equal((await preflight(ctx)).prior_install,true);
 assert.equal(await ctx.one(`select count(*)::int v from pg_proc p cross join pg_roles r
  where p.pronamespace='tw_identity'::regnamespace and (p.proname like '%_v4'
   or p.proname in ('account_database_quota_v1','reserve_output_replacement','database_quota_scope_v1','file_quota_completion_v3'))
   and r.rolname in ('anon','authenticated','authenticator','service_role','tw_attachment_service','tw_attachment_cleanup')
   and has_function_privilege(r.oid,p.oid,'execute')`),0);
 const recoverAfter=await db.checkpoint();
 await db.exec('begin;alter type tw_identity.output_renewal_v4 add attribute unexpected text');
 assert.notDeepEqual((await capture(ctx,metered)).core.schema,after.core.schema);
 await db.exec('rollback');
 console.log('PASS grant drift and a changed renewal type are visible to the comparison');
 await gates(ctx,true);
 await checkCapacity(ctx,draft);
 await recoverAfter();
 assert.deepEqual(await capture(ctx,metered),after);
 await proveAccess(ctx,draft,released,page,list);
 for(const f of [draft,released])await audit(ctx,f);
 assert.deepEqual(await capture(ctx,metered),after);
 console.log('PASS upgraded archive restores role memberships, grants, constraints, balances and isolated applicant access');
 await recoverBefore();
 assert.deepEqual(await capture(ctx,tables),original);
 await db.exec(full);
 assert.deepEqual(await capture(ctx,metered),after);
 console.log('PASS original archive remains reusable and replay produces the same upgraded snapshot');
}
