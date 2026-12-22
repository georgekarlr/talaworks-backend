// Private two-session rehearsal. Only called with a fresh loopback cluster.
// No URL, production execution mode or external session is accepted.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
import {installCurrent,preflight,capture,open} from './check-output-hosted.mjs';
import {changes,gates,migrationBodies} from './check-output-upgrade.mjs';
import {tables,metered} from './check-output-quota.mjs';

const gate='tw_identity.data_intake_gate';
const state=async session=>(await session.query('select to_jsonb(g) v from '+gate+' g')).rows.map(r=>r.v);
const activity=async ctx=>(await ctx.query(ctx.sql('d2-output-maintenance-preflight')))[0];
const expectedPolicy={restricted_owner:true,roles_present:true,function_drift:[],gate_inventory:true,
 open_gates:open,meter_inventory:true,managed_guards:true,constraints_present:true,inspection_key_present:false,
 recovery_history:false,unfinished_removal:false,populated_review_required:false,prior_install:false};
const quiet={workflow_drift:[],gate_shape:true,lock_targets:true,conflicting_locks:0,queued_locks:0};

export {installWorkflow,maintenance,observed};
async function installWorkflow(ctx){
 const {db,functions}=ctx;
 await installCurrent(ctx);
 await gates(ctx,false);
 // Replace the earlier no-op permission check with the repository's intake
 // and workflow gates. Identity, group roles and case projection stay synthetic.
 await db.exec([
  functions('d1-data-intake','require_data_intake'),
  functions('d1-data-processing','require_data_processing').replace('create function','create or replace function'),
  functions('d1-data-processing','data_my_history'),
  'revoke execute on all functions in schema tw_identity,tw_billing_private from public;',
  'update '+gate+' set enabled=true,processing_enabled=true,attachment_planning_enabled=true;'
 ].join('\n'));
 const names=await ctx.query(`select attname from pg_attribute where attrelid='tw_identity.data_intake_gate'::regclass
  and attnum>0 and not attisdropped`);
 const columns=names.map(({attname})=>{
  assert.match(attname,/^[a-z_]+$/);
  return 'alter column '+attname+' set not null';
 });
 await db.exec('alter table '+gate+' add check(singleton),'+columns.join(','));
}

async function fixture(ctx){
 const {db,query}=ctx;
 await installWorkflow(ctx);
 const [org,group,applicant,staff,submission]=Array.from({length:5},()=>randomUUID());
 await query('insert into tw_identity.principals values ($1),($2)',[applicant,staff]);
 await query('insert into tw_identity.organizations values ($1)',[org]);
 await query("insert into tw_identity.groups values ($1,$2,'active','Records')",[org,group]);
 await query("insert into public.staff values ($1,$2,$3,'Processor')",[org,group,staff]);
 await query("insert into tw_identity.intake_rule_versions values ($1,$2,1,'[]')",[org,group]);
 await query("insert into tw_identity.data_submissions values ($1,$2,$3,$4,1,1,'draft',now())",[submission,org,group,applicant]);
 await query("update tw_identity.data_submissions set status='submitted' where id=$1",[submission]);
 await db.exec('alter role postgres nosuperuser');
 await db.fork('review_maintenance');
 const actor=async(session,id)=>session.query("select set_config('fixture.actor',$1,false)",[id]);
 async function history(session=db.peer,id=applicant){
  await actor(session,id);
  return ctx.one('select tw_identity.data_my_history($1) v',[submission],session);
 }
 async function start(){
  await actor(db.peer,staff);
  return ctx.one("select tw_identity.data_staff_command($1,$2,$3,1,'start_review','') v",
   [org,group,submission],db.peer);
 }
 return {history,start};
}

// Acquire the strongest planned mode for each target before changing a flag.
// Plain gate readers can still see the last committed settings. Incompatible
// writers that arrive later may wait until the transaction ends.
const locks=`
 lock table tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1 in exclusive mode nowait;
 lock table tw_identity.approval_output_reservations,tw_identity.storage_attempts_v2,
  tw_identity.storage_removal_jobs_v3 in access exclusive mode nowait;
 lock table tw_identity.storage_dispatch_v2,tw_identity.storage_recovery_jobs_v2,tw_identity.principals,
  tw_attachment_http_private.user_storage_proof_key in share row exclusive mode nowait;`;

async function observed(ctx,session=ctx.db){
 const {rows}=await session.query(ctx.sql('d2-output-maintenance-state'));
 assert.equal(rows.length,1);
 return rows[0].observed_state;
}

async function maintenance(ctx,{closed,installed,restored}={}){
 const {db}=ctx;
 const bodies=migrationBodies(ctx,changes);
 await db.exec('begin');
 try{
  await db.exec("set local lock_timeout='250ms';set local statement_timeout='10s';set local idle_in_transaction_session_timeout='15s';"+locks);
  assert.deepEqual(await preflight(ctx),expectedPolicy,'Hosted baseline changed');
  assert.deepEqual(await activity(ctx),quiet,'Maintenance checks failed');
  assert.equal(await observed(ctx),'original','Unexpected maintenance state');
  const before=await state(db);
  const off=before.map(row=>({...row,enabled:false,processing_enabled:false,attachment_planning_enabled:false}));
  assert.ok(Object.values(before[0]).every(v=>typeof v==='boolean'));
  assert.deepEqual(Object.keys(off[0]).filter(k=>off[0][k]),['singleton']);
  assert.equal((await db.exec('update '+gate+' set enabled=false,processing_enabled=false,attachment_planning_enabled=false where singleton')).rowCount,1);
  assert.deepEqual(await state(db),off);
  await closed?.();
  for(const body of bodies)await db.exec(body);
  await installed?.();
  assert.deepEqual(await state(db),off,'Workflow drift during upgrade');
  assert.equal((await db.exec('update '+gate+' set enabled=true,processing_enabled=true,attachment_planning_enabled=true where singleton')).rowCount,1);
  await restored?.();
  assert.deepEqual(await state(db),before,'Workflow restoration failed');
  assert.equal(await observed(ctx),'upgraded','Private installation check failed');
  assert.equal((await db.exec('commit')).command,'COMMIT');
 }catch(error){
  await db.exec('rollback');
  throw error;
 }
}

// Observe the actual wait, without relying on a scheduler delay for ordering.
async function waitForStaff(ctx){
 const deadline=Date.now()+3000;
 while(!await ctx.one('select pg_backend_pid()=any(pg_blocking_pids($1)) v',[ctx.db.peer.processID])){
  assert.ok(Date.now()<deadline,'Expected the staff command to wait for the maintenance transaction');
  await delay(10);
 }
}

async function rejectUnchanged(ctx,options,reason){
 const before=await capture(ctx,tables);
 await assert.rejects(maintenance(ctx,options),reason);
 assert.deepEqual(await capture(ctx,tables),before);
}

async function testConflicts(ctx,f){
 const {db}=ctx;
 // The first writer must keep its work and be free to commit or abort.
 await db.peer.query('begin');
 try{
  const active=await f.start();
  assert.equal(active.submission.revision,2);
  assert.ok((await activity(ctx)).conflicting_locks>0);
  await rejectUnchanged(ctx,{}, {code:'55P03'});
  assert.deepEqual((await f.history()).workflow,active.workflow);
 }finally{await db.peer.query('rollback');}
 console.log('PASS an in-flight staff update wins and retains its uncommitted revision');
 for(const sql of [
  'select 1 from tw_identity.storage_removal_jobs_v3 limit 1',
  'select 1 from tw_identity.data_intake_gate for share',
  'lock table tw_identity.principals in row exclusive mode'
 ]){
  await db.peer.query('begin');
  try{
   await db.peer.query(sql);
   assert.ok((await activity(ctx)).conflicting_locks>0);
   await rejectUnchanged(ctx,{}, {code:'55P03'});
  }finally{await db.peer.query('rollback');}
 }
 console.log('PASS conflicting storage reads, switch locks and identity writes prevent maintenance before any flag changes');
}

async function testFailures(ctx,f){
 const {db}=ctx;
 const before=await state(db),history=await f.history();
 for(const flag of ['processing_enabled=false','staff_output_pages_enabled=true']){
  await db.exec('update '+gate+' set '+flag);
  await rejectUnchanged(ctx,{},/Hosted baseline changed/);
  await db.exec('update '+gate+' set processing_enabled=true,staff_output_pages_enabled=false');
 }
 assert.deepEqual(await state(db),before);
 console.log('PASS a different workflow selection or active file switch is preserved and rejected');
 await rejectUnchanged(ctx,{closed:async()=>{
  assert.deepEqual(await state(db.peer),before);
  assert.deepEqual(await f.history(),history);
  assert.equal(await observed(ctx,db.peer),'review');
  await assert.rejects(f.history(db),/Data intake disabled/);
  throw Error('Closed window failure');
 }},/Closed window failure/);
 console.log('PASS the migration sees closed intake while an applicant still reads the last committed history');
 await rejectUnchanged(ctx,{installed:()=>db.exec('grant select on tw_identity.output_unused_claims_v4 to authenticated')},
  /Private installation check failed/);
 await rejectUnchanged(ctx,{installed:()=>db.exec('update '+gate+' set attachment_transfers_enabled=true')},
  /Workflow drift during upgrade/);
 await rejectUnchanged(ctx,{restored:()=>db.exec('update '+gate+' set enabled=false')},
  /Workflow restoration failed/);
 await rejectUnchanged(ctx,{restored:()=>db.exec('select 1/0')},{code:'22012'});
 console.log('PASS a leaked grant, flag drift, incomplete restoration and late SQL error each roll back all six changes');
 await rejectUnchanged(ctx,{installed:async()=>{
  await db.reconnect();
  throw Error('Lost maintenance connection');
 }},/Lost maintenance connection/);
 assert.deepEqual(await state(db.peer),before);
 assert.deepEqual(await f.history(),history);
 assert.equal(await observed(ctx),'original');
 console.log('PASS closing the session before commit restores the old schema and all 23 original settings');
}

async function testArrival(ctx,f,abort){
 const {db}=ctx;
 const before=await state(db),history=await f.history();
 let staff;
 async function installed(){
  assert.deepEqual(await state(db.peer),before);
  assert.deepEqual(await f.history(),history);
  staff=f.start().then(value=>({value}),error=>({error}));
  await waitForStaff(ctx);
  if(abort)throw Error('Abort while staff waits');
 }
 try{
  if(abort)await assert.rejects(maintenance(ctx,{installed}),/Abort while staff waits/);
  else await maintenance(ctx,{installed});
 }finally{await staff;}
 const result=await staff;
 assert.ifError(result.error);
 assert.equal(result.value.submission.revision,2);
 assert.equal(result.value.workflow.state,'in_review');
 assert.equal(result.value.workflow.history.length,1);
 assert.deepEqual((await f.history()).workflow,result.value.workflow);
 await assert.rejects(f.history(db.peer,randomUUID()),{code:'42501'});
 await assert.rejects(f.start(),{code:'40001'});
 assert.equal(await ctx.one("select count(*)::int v from tw_identity.audit where event='data_case_start_review'"),1);
 assert.equal(await ctx.one('select count(*)::int v from tw_identity.data_case_events'),1);
 assert.deepEqual(await state(db),before);
 assert.equal((await preflight(ctx)).prior_install,!abort);
 console.log('PASS waiting staff command finishes once after '+(abort?'rollback':'commit')+' with applicant isolation and stale retry denial');
}

export async function checkMaintenance(ctx){
 const {db}=ctx,f=await fixture(ctx);
 assert.deepEqual(await preflight(ctx),expectedPolicy);
 assert.deepEqual(await activity(ctx),quiet);
 const original=await capture(ctx,tables);
 await testConflicts(ctx,f);
 await testFailures(ctx,f);
 assert.deepEqual(await capture(ctx,tables),original);
 await db.fork('review_rollback');
 await testArrival(ctx,f,true);
 await db.fork('review_commit','review_maintenance');
 await testArrival(ctx,f,false);
 await db.fork('review_final','review_maintenance');
 assert.deepEqual(await capture(ctx,tables),original);
 const history=await f.history();
 // Simulate a lost reply after the server commits. The observer has no
 // previous session state. It must never replay the transaction on its own.
 await assert.rejects((async()=>{
  await maintenance(ctx);
  await db.reconnect();
  throw Error('Commit reply lost');
 })(),/Commit reply lost/);
 assert.equal(await observed(ctx),'upgraded');
 const upgraded=await capture(ctx,metered);
 await db.exec('begin;grant execute on function tw_identity.output_history_guarded_v4() to authenticated');
 assert.equal(await observed(ctx),'review');
 await db.exec('rollback');
 console.log('PASS a fresh session recognizes a committed upgrade and flags an unexpected caller grant');
 assert.deepEqual(upgraded.core.data.filter(row=>!row.name.startsWith('output_')),original.core.data);
 for(const key of ['roles','grants','billing','terms'])assert.deepEqual(upgraded[key],original[key]);
 assert.deepEqual(await f.history(),history);
 assert.deepEqual(await activity(ctx),quiet);
 assert.equal(await observed(ctx),'upgraded');
 await assert.rejects(maintenance(ctx),/Hosted baseline changed/);
 assert.deepEqual(await capture(ctx,metered),upgraded);
 console.log('PASS successful maintenance preserves records, counters, role memberships and flags and rejects duplicate installation');
}
