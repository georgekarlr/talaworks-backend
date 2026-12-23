// Disposable PGlite database, in-memory payments and logical byte counts.
// No real organization, file transfer, destructive cleanup or provider call.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {ownerFixture} from './annual-owner-fixture.mjs';

const f=await ownerFixture({storage:true});
const {db,org,sql}=f;
const group=randomUUID(),paused=randomUUID(),dest=randomUUID(),other=randomUUID();
const rows=async(s,args=[])=>(await db.query(s,args)).rows;
const one=async(s,args=[])=>(await rows(s,args))[0].v;
const meter=()=>one('select tw_identity.organization_database_capacity_v1($1) v',[org]);
const charge=()=>one('select tw_identity.destination_charged_bytes($1)::bigint v',[dest]);
const reserve=(bytes=1)=>rows('insert into tw_identity.attachment_reservations(org_id,group_id,destination_id,expected_bytes) values($1,$2,$3,$4)',[org,group,other,bytes]);
const reduce=(before,after,id=randomUUID(),g=paused,d=dest,limit=1000000000)=>one(
 'select tw_billing_private.reduce_managed_overage_v1($1,$2,$3,$4,$5,$6,$7)::bigint v',
 [org,g,d,id,limit,before,after]);
const audit=()=>rows('select prior_bytes,new_bytes,charged_bytes from tw_billing_private.storage_reductions_v1 order by prior_bytes desc');
const advance=at=>rows("select set_config('test.at',$1,false)",[at]);
async function pay(command){
 assert.equal((await f.ok(command)).status,'checkout');
 await f.notify(f.attempt('paid'),true,true);
 assert.equal((await f.monitor()).unresolved,0);
 await f.process();
 const status=await f.ok();
 assert.equal(status.pending,null);
 return status;
}
function section(name,start,end){
 const source=sql(name),a=source.indexOf(start),b=end?source.indexOf(end,a):source.length;
 assert.ok(a>=0&&b>a,'Missing SQL section '+start);
 return source.slice(a,b);
}
async function install(){
 // Install real measurement, completion, enrollment and admission functions.
 // Substitute the test clock only where a rule reads the current time.
 const timed=s=>s.replaceAll('clock_timestamp()','tw_identity.test_clock()').replaceAll('statement_timestamp()','tw_identity.test_clock()');
 await db.exec(`
  create function tw_identity.test_clock() returns timestamptz language sql stable as $clock$
    select coalesce(nullif(current_setting('test.at',true),'')::timestamptz,statement_timestamp())
  $clock$;
  alter table tw_identity.organization_database_quota_v1
    add used_bytes bigint default 0,add reserved_bytes bigint default 0,
    add enforcement_enabled boolean default false,add policy_mode text default 'data_only';
  create table tw_identity.groups(id uuid primary key,org_id uuid,name text,status text);
  create table tw_identity.attachment_destinations(id uuid primary key,org_id uuid,group_id uuid,mode text,quota_bytes bigint,enabled boolean,verified_at timestamptz);
  create table tw_identity.storage_destination_budget_v2(destination_id uuid primary key,max_held_bytes bigint);
  create table tw_identity.managed_destination_bindings(destination_id uuid primary key,provider text);
  create table tw_identity.byos_destination_bindings(destination_id uuid);
  create table tw_identity.storage_attempts_v2(destination_id uuid,submission_id uuid);
  create table tw_identity.attachment_reservations(org_id uuid,group_id uuid,destination_id uuid,expected_bytes bigint,released_at timestamptz);
  create table tw_identity.approval_output_reservations(draft_id uuid,destination_id uuid,expected_bytes bigint,released_at timestamptz);
  create table tw_identity.approval_output_drafts(id uuid,submission_id uuid);
  create table tw_identity.data_submissions(id uuid,org_id uuid,group_id uuid,status text);
  create table tw_identity.data_case_workflow(submission_id uuid,state text);
  create table tw_identity.database_case_completion_v1(submission_id uuid,org_id uuid);
 `);
 const functions=[
  section('hosted-organization-database-quota-13d17','CREATE FUNCTION tw_identity.database_quota_scope_v1','REVOKE ALL ON FUNCTION'),
  section('hosted-paid-data-only-admission-13d20g','CREATE FUNCTION tw_identity.data_only_quota_essential_v2','REVOKE ALL ON FUNCTION'),
  section('hosted-paid-file-quota-admission-13d20h','CREATE FUNCTION tw_identity.require_paid_file_allocation_v3','REVOKE ALL ON FUNCTION'),
  section('d2-output-staging-candidate','create function tw_identity.destination_charged_bytes','create or replace function tw_identity.reserve_attachment'),
  section('annual-renewals','CREATE OR REPLACE FUNCTION tw_billing_private.paid_database_term_matches_v2','CREATE OR REPLACE FUNCTION tw_billing_private.paid_managed_bytes_v3'),
  section('independent-storage','CREATE OR REPLACE FUNCTION tw_billing_private.paid_managed_bytes_v3','CREATE OR REPLACE FUNCTION tw_billing_private.current_organization_entitlement'),
  section('independent-storage','CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1'),
  sql('effective-database-capacity'),sql('managed-admission')
 ];
 await db.exec(timed(functions.join('\n')));
 await db.exec(sql('storage-overage-recovery'));
 await db.exec(`create trigger quota_enrollment before update of enforcement_enabled,policy_mode on tw_identity.organization_database_quota_v1
   for each row execute function tw_identity.guard_data_only_quota_activation_v2();`);
 for(const table of ['groups','attachment_destinations','attachment_reservations','approval_output_reservations']){
  await db.exec('create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.'+table+
    ' for each row execute function tw_identity.account_database_quota_v1()');
 }
}
try{
 await f.enable();
 const response=await fetch(f.base+'/annual-review',{method:'POST',headers:f.headers,body:JSON.stringify({
  revision:0,version:1,staffSeats:1,additionalDatabaseGb:0,managedStorageTb:0})});
 assert.equal(response.status,200);
 const saved=await response.json();
 const plan={action:'start',amount:saved.annualMinor,revision:saved.revision,version:saved.version,lastInvoice:null};
 const base=await pay(plan),lastInvoice=base.receipts[0].invoiceId;
 let offer=base.storageOffer;
 for(const kind of ['database','files']){
  const status=await pay({action:'start',lastInvoice,revision:offer.revision,version:offer.version,
    amount:offer[kind],storage:{kind,units:1,extensionId:null}});
  offer=status.storageOffer;
 }
 const covered=await pay({...plan,lastInvoice});
 const ends=covered.storageExtensions.map(e=>Date.parse(e.endsAt));
 assert.equal(ends.length,2);
 await install();
 await rows("insert into tw_identity.groups values($1,$2,'Records','active'),($3,$2,'Archive','paused')",[group,org,paused]);
 await rows(`insert into tw_identity.attachment_destinations values
  ($1,$2,$3,'talaworks_managed',700000000,false,null),($4,$2,$5,'talaworks_managed',800000000,true,now())`,
  [dest,org,paused,other,group]);
 await rows("insert into tw_identity.managed_destination_bindings values($1,'b2_native_v4'),($2,'b2_native_v4')",[dest,other]);
 await rows("insert into tw_identity.storage_destination_budget_v2 values($1,100000000),($2,100000000)",[dest,other]);
 await rows("update tw_identity.organization_database_quota_v1 set policy_mode='files',enforcement_enabled=true where org_id=$1",[org]);
 await reserve();
 // Model an already stored file and outstanding output reservation on the paused destination.
 // Restore the enabled state and group only for admission of the synthetic history.
 await rows("update tw_identity.groups set status='active' where id=$1",[paused]);
 await rows("update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id=$1",[dest]);
 const sub=randomUUID(),draft=randomUUID();
 await rows("insert into tw_identity.data_submissions values($1,$2,$3,'closed')",[sub,org,paused]);
 await rows("insert into tw_identity.approval_output_drafts values($1,$2)",[draft,sub]);
 await rows("insert into tw_identity.attachment_reservations select $1,$2,$3,10000000,null from generate_series(1,20)",[org,paused,dest]);
 await rows("insert into tw_identity.approval_output_reservations values($1,$2,1,null)",[draft,dest]);
 await rows('insert into tw_identity.storage_attempts_v2(destination_id,submission_id) values($1,$2)',[dest,sub]);
 await rows("update tw_identity.attachment_destinations set enabled=false where id=$1",[dest]);
 await rows("update tw_identity.groups set status='paused' where id=$1",[paused]);
 await rows('update tw_identity.organization_database_quota_v1 set used_bytes=900000002,reserved_bytes=100000000 where org_id=$1',[org]);
 await advance(new Date(Math.min(...ends)-1).toISOString());
 assert.equal((await meter()).limitBytes,2000000000);
 await advance(new Date(Math.max(...ends)).toISOString());
 const before=await meter();
 assert.equal(before.limitBytes,1000000000);
 assert.equal(before.availableBytes,0);
 assert.equal(before.reservedBytes,100000000);
 const rename=name=>rows('update tw_identity.groups set name=$1 where id=$2',[name,group]);
 await assert.rejects(rename('Records!'),/database capacity unavailable/);
 assert.deepEqual(await meter(),before);
 await rename('Reco');
 assert.equal((await meter()).availableBytes,1);
 await rename('Recor');
 assert.equal((await meter()).availableBytes,0);
 await assert.rejects(rename('Record'),/database capacity unavailable/);
 assert.equal(await charge(),200000001);
 console.log('PASS actual quota trigger, extension expiry, retained reservations, smaller edit, exact fit and one-byte excess');

 await assert.rejects(reserve(),/allocation exceeds/);
 await assert.rejects(reduce(700000000,300000000),/changed or busy/);
 await rows('delete from tw_identity.storage_attempts_v2 where destination_id=$1',[dest]);
 await assert.rejects(reduce(700000000,600000000,randomUUID(),paused,dest,1001000000000),/Allowance changed/);
 await assert.rejects(reduce(700000000,200000000),/exceeds unused/);
 await assert.rejects(reduce(700000000,700000001),/Invalid allocation/);
 await assert.rejects(reduce(700000000,300000000,randomUUID(),group),/changed or busy/);
 await assert.rejects(reduce(800000000,700000000,randomUUID(),group,other),/changed or busy/);
 for(const role of ['tw_annual_monitor','authenticated','service_role','anon']){
  await db.exec('set session authorization '+role);
  try{
   await assert.rejects(reduce(700000000,300000000),/permission denied/);
   await assert.rejects(audit(),/permission denied/);
  }finally{await db.exec('set session authorization postgres');}
 }
 assert.deepEqual(await audit(),[]);
 // Authorized release remains possible even with both quotas exhausted.
 await rows('update tw_identity.approval_output_reservations set released_at=now() where draft_id=$1',[draft]);
 assert.equal(await charge(),200000000);
 await rows('update tw_identity.storage_destination_budget_v2 set max_held_bytes=200000001 where destination_id=$1',[dest]);
 await assert.rejects(reduce(700000000,200000000),/exceeds unused/);
 await rows('update tw_identity.storage_destination_budget_v2 set max_held_bytes=100000000 where destination_id=$1',[dest]);
 const caseId=randomUUID();
 assert.equal(await reduce(700000000,200000001,caseId),1);
 await assert.rejects(reduce(700000000,200000000),/changed or busy/);
 await assert.rejects(reduce(200000001,200000000,caseId),/unique/);
 await assert.rejects(reserve(),/allocation exceeds/);
 assert.equal(await reduce(200000001,200000000),0);
 assert.equal(await charge(),200000000);
 assert.equal((await audit()).length,2);
 await assert.rejects(db.exec('delete from tw_billing_private.storage_reductions_v1'),/immutable/);
 assert.equal(await one('select enabled v from tw_identity.attachment_destinations where id=$1',[dest]),false);
 await assert.rejects(reserve(),/database capacity unavailable/);
 console.log('PASS disabled destination only, stored bytes, pending output, transfer budget, restricted roles and partial recovery');

 // A released database reservation frees space for a new managed reservation.
 await rows('update tw_identity.organization_database_quota_v1 set reserved_bytes=0 where org_id=$1',[org]);
 await reserve();
 await assert.rejects(rows(`insert into tw_identity.attachment_reservations
  select $1,$2,$3,10000000,null from generate_series(1,80)`,[org,group,other]),/exceeds its assignment/);
 assert.equal(await one('select tw_identity.destination_charged_bytes($1)::bigint v',[other]),2);
 assert.deepEqual((await f.ok()).receipts,covered.receipts);
 assert.deepEqual((await f.ok()).storageReceipts,covered.storageReceipts);
 assert.equal(f.posts(),4);
 await advance(covered.receipts[0].endsAt);
 await assert.rejects(reserve(),/Current organization subscription required/);
 assert.equal((await meter()).limitBytes,null);
 console.log('PASS restored file admission, independent database limit, unchanged receipts and expired base denial');
}finally{await f.close();}
