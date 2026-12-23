// Disposable Postgres only. Inject synthetic provider replies into the real
// managed destination coordinator. No network, live credentials or project URL.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {projectOrganizationDetail} from '../src/http/organization-detail.ts';
import {planCentralManagedGroups} from '../src/storage/managed-group-plan.ts';
import {checkManagedDestination} from '../src/storage/managed-preflight.ts';

const {PGlite}=createRequire(import.meta.url)(process.env.TALAWORKS_TEST_PGLITE||'@electric-sql/pglite');
const db=new PGlite();
const read=path=>readFileSync(new URL(path,import.meta.url),'utf8');
const sql=name=>read('../docs/sql/'+name+'.sql');
const query=async(text,args=[])=> (await db.query(text,args)).rows;
const one=async(text,args)=>(await query(text,args))[0].v;
function section(name,start,stop){
 const source=sql(name),a=source.indexOf(start),b=source.indexOf(stop,a);
 assert.ok(a>=0&&b>a,'Missing SQL section in '+name);
 return source.slice(a,b);
}
async function install(){
 const quota='hosted-paid-file-quota-admission-13d20h';
 await db.exec([
  'BEGIN;',read('../tests/managed-pilot-fixture.sql'),
  section('d2-attachment-planning-candidate','create table tw_identity.attachment_destinations(','create table tw_identity.group_attachment_plans('),
  section('d2-managed-binding-candidate','create function tw_identity.guard_managed_binding()', 'create or replace function tw_identity.guard_byos_registration()'),
  section('d2-output-staging-candidate','create function tw_identity.destination_charged_bytes','create or replace function tw_identity.reserve_attachment'),
  section('effective-database-capacity','CREATE OR REPLACE FUNCTION tw_identity.organization_database_capacity_v1','CREATE OR REPLACE FUNCTION tw_identity.guard_data_only_quota_activation_v2'),
  section(quota,'CREATE OR REPLACE FUNCTION tw_identity.guard_data_only_quota_activation_v2','DROP TRIGGER quota_data_only_activation_v2'),
  section(quota,'CREATE TRIGGER quota_data_only_activation_v2','REVOKE ALL ON FUNCTION tw_identity.enable_paid_file_quota_v3'),
  ...['managed-file-capacity','managed-preflight','managed-activation','managed-admission','20261217185634_managed_storage_inventory_v1','central-managed-bucket'].map(sql),
  'COMMIT;'
 ].join('\n'));
}

const exportViews=process.argv.includes('--owner-snapshots');
const report=exportViews?console.error:console.log;
const views={};
async function capture(label){
 const raw=await one('select tw_identity.org_detail($1) v',[org]);
 const detail=projectOrganizationDetail(raw,org);
 assert.doesNotMatch(JSON.stringify(detail),/fixture-account|fixture-bucket|fingerprint|keyId|destinationId/);
 views[label]=detail;
 return detail;
}
const [org,group,dest,owner,other,submission,draft]=Array.from({length:7},()=>randomUUID());
const target={orgId:org,groupId:group,destinationId:dest};
const ids=[org,group,dest];
const config={destinationId:dest,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'org-'+org+'/',
 keyId:'fixture-transfer',applicationKey:'synthetic-transfer-key-for-local-tests'};
const full=config.prefix+dest+'/';
const stage=()=>query('select tw_attachment_http_private.stage_central_group_v1($1,$2,$3,600000000,2,1000,4,2000)',ids);
const enroll=()=>query('select tw_identity.enable_paid_file_quota_v3($1)',[org]);
const meter=()=>one('select tw_identity.owner_managed_files_v1($1) v',[org]);
const inventorySql=read('central-managed-inventory.sql');
const plan=async()=>planCentralManagedGroups((await query(inventorySql))[0]?.inventory);
const gate=()=>one('select attachment_transfers_enabled v from tw_identity.data_intake_gate');
async function ownerStage(stage,charged='0'){
 const summary=await meter();
 assert.equal(summary.groups.length,1);
 assert.equal(summary.groups[0].stage,stage);
 assert.equal(summary.allocatedBytes,stage==='unassigned'?'0':'600000000');
 assert.equal(summary.chargedBytes,charged);
 assert.equal(summary.groups[0].chargedBytes,charged);
 assert.equal(summary.verifiedGroups,Number(stage==='activated'));
 assert.doesNotMatch(JSON.stringify(summary),/fixture-account|fixture-bucket|fingerprint|keyId|destinationId/);
 assert.equal(await gate(),false);
}
async function seed(){
 await assert.rejects(plan(),/MANAGED_GROUP_PLAN_DENIED/);
 await query('insert into tw_attachment_http_private.managed_bucket_v1(account_id,bucket_id,bucket_name) values($1,$2,$3)',
  [config.accountId,config.bucketId,'fixture-bucket-name']);
 assert.deepEqual((await plan()).scopes,[]);
 await query('insert into fixture values($1,$2,null)',[owner,org]);
 await query("insert into tw_identity.organizations values($1,$2,'active')",[org,owner]);
 await query("insert into tw_identity.memberships values($1,$2,'active')",[org,owner]);
 await query("insert into tw_identity.groups values($1,$2,$3,'Records','active')",[group,org,owner]);
 await query("insert into tw_identity.group_grants values($1,$2,$3,'Owner')",[org,group,owner]);
 await query('insert into tw_identity.organization_database_quota_v1(org_id) values($1)',[org]);
 await assert.rejects(stage(),/Current paid allowance required/);
 await query('update fixture set allowance=1000000000');
 await ownerStage('unassigned');
 await capture('unassigned');
 await assert.rejects(enroll(),/Initial file quota enrollment unavailable/);
 await stage();
 await assert.rejects(stage(),/Group already configured/);
 await ownerStage('assigned');
 assert.equal((await plan()).scopes[0].namePrefix,undefined);
 await enroll();
 await capture('assigned');
 const [entry]=(await plan()).scopes;
 assert.equal(entry.status,'binding-matches');
 assert.equal(entry.namePrefix,full);
 await query("insert into tw_identity.memberships values($1,$2,'active')",[org,other]);
 await query('update fixture set actor=$1',[other]);
 const staff=await capture('staff');
 assert.ok(!('managedFiles' in staff||'databaseCapacity' in staff));
 await assert.rejects(meter(),/Owner required/);
 await query('update fixture set actor=$1',[owner]);
 report('PASS fixed bucket staging, duplicate rejection, quota enrollment, scoped inventory and owner-only visibility');
}

// Each database call is a separate transaction. The fixture can change the
// database during the provider check, just as a second operator could.
function operation(action,{duringLookup,unfinished=false,loseReply=false}={}){
 const steps=[];
 const controller=new AbortController();
 const check=async(scope,before,record,activation)=>{
  steps.push(before?'finish':'start');
  assert.deepEqual(scope,target);
  const result=activation?
   await one('select tw_identity.activate_managed_group_v1($1,$2,$3,$4) v',[...ids,before]):
   await one('select tw_identity.managed_preflight_v1($1,$2,$3,$4,$5) v',[...ids,before,record]);
  if(before&&loseReply)controller.abort();
  return result;
 };
 const api='https://api001.backblazeb2.com';
 const http=async(input,init)=>{
  const url=String(input),method=url.split('/').at(-1);
  steps.push(method);
  const json=v=>Response.json(v);
  if(method==='b2_authorize_account'){
   assert.equal(url,'https://api.backblazeb2.com/b2api/v4/b2_authorize_account');
   return json({accountId:config.accountId,authorizationToken:'synthetic-token',apiInfo:{storageApi:{
    apiUrl:api,downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:config.bucketId}],
     namePrefix:full,capabilities:['listBuckets','listFiles','readFiles','writeFiles']}}}});
  }
  assert.equal(url,api+'/b2api/v4/'+method);
  const body=JSON.parse(init.body);
  assert.equal(body.bucketId,config.bucketId);
  if(method==='b2_list_buckets')return json({buckets:[{bucketId:config.bucketId,bucketType:'allPrivate'}]});
  assert.equal(body.maxFileCount,1);
  if(method==='b2_list_file_versions'){
   assert.equal(body.prefix,full);
   return json({files:[],nextFileName:null,nextFileId:null});
  }
  assert.equal(method,'b2_list_unfinished_large_files');
  assert.equal(body.namePrefix,full);
  await duringLookup?.();
  return json({files:unfinished?[{}]:[],nextFileId:null});
 };
 return {steps,run:()=>checkManagedDestination(target,config,action,check,controller.signal,http)};
}
const sequence=['start','b2_authorize_account','b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files','finish'];
async function blocked(action,options,expected){
 const op=operation(action,options);
 await assert.rejects(op.run(),{message:'MANAGED_DESTINATION_NOT_CONFIRMED'});
 assert.deepEqual(op.steps,expected);
}
async function complete(action,status){
 const op=operation(action);
 assert.deepEqual(await op.run(),{status,enabled:action==='activate'});
 assert.deepEqual(op.steps,sequence);
}
async function verify(){
 await blocked('activate',{},['start']);
 await complete(false,'checked');
 await ownerStage('assigned');
 await blocked(true,{unfinished:true},sequence.slice(0,-1));
 await ownerStage('assigned');
 await complete(true,'recorded');
 await capture('checked');
 await ownerStage('checked');
 report('PASS dry run left no record, unfinished upload blocked recording and verified folder stayed disabled');

 // Simulate a service switch changing while the provider request is pending.
 await blocked('activate',{duringLookup:()=>query('update tw_identity.data_intake_gate set attachment_transfers_enabled=true')},sequence);
 await query('update tw_identity.data_intake_gate set attachment_transfers_enabled=false');
 await ownerStage('checked');
 await blocked('activate',{duringLookup:()=>query("update tw_identity.groups set status='paused'")},sequence);
 assert.deepEqual((await plan()).scopes,[]);
 await query("update tw_identity.groups set status='active'");
 await ownerStage('checked');
 await blocked('activate',{duringLookup:()=>query('update fixture set allowance=500000000')},sequence);
 assert.equal((await plan()).scopes[0].status,'over-allocated');
 await query('update fixture set allowance=1000000000');
 await ownerStage('checked');
 // Even an identical value in a replacement row invalidates the first snapshot.
 await blocked('activate',{duringLookup:()=>query('update tw_identity.attachment_destinations set quota_bytes=quota_bytes')},sequence);
 await ownerStage('checked');
 report('PASS switch change, group pause, allowance reduction and stale revision prevented activation');

 await blocked('activate',{loseReply:true},sequence);
 // The commit landed. Reconcile by reading the state, never by repeating the write.
 await ownerStage('activated');
 const suspend=()=>query('select tw_identity.suspend_managed_group_v1($1,$2,$3)',ids);
 await suspend();
 await ownerStage('checked');
 await complete('activate','activated');
 await ownerStage('activated');
 report('PASS lost activation reply reconciled by readback, suspension and explicit activation with transfers closed');
}

// Exercise only the database admission triggers. No public route is enabled.
async function admission(){
 await query("insert into tw_identity.data_submissions values($1,$2,$3,'draft')",[submission,org,group]);
 await query('insert into tw_identity.approval_output_drafts values($1,$2)',[draft,submission]);
 const paths=[
  ()=>query('insert into tw_identity.attachment_reservations values($1,$2,$3,64,null)',ids),
  ()=>query('insert into tw_identity.approval_output_reservations values($1,$2,36,null)',[draft,dest]),
  ()=>query('insert into tw_identity.storage_attempts_v2 values($1,$2)',[submission,dest])
 ];
 for(const insert of paths)await insert();
 await ownerStage('activated','100');
 await capture('activated');
 await query("update tw_identity.groups set status='paused'");
 const paused=await capture('paused');
 assert.equal(paused.managedFiles.verifiedGroups,0);
 await query("update tw_identity.groups set status='active'");
 await query('select tw_identity.suspend_managed_group_v1($1,$2,$3)',ids);
 for(const insert of paths)await assert.rejects(insert(),/Managed storage unavailable for this group/);
 await ownerStage('checked','100');
 await capture('suspended');
 await blocked('activate',{},['start']);
 assert.equal((await meter()).allocatedBytes,'600000000');
 report('PASS suspension blocked all three new-work paths and retained charges for both reservations');
}
try{
 await install();
 await seed();
 await verify();
 await admission();
 await query('update tw_identity.organization_database_quota_v1 set used_bytes=80,reserved_bytes=20');
 await query('update fixture set allowance=null');
 const expired=await capture('expired');
 assert.equal(expired.databaseCapacity.enforcementEnabled,true);
 assert.equal(expired.databaseCapacity.limitBytes,null);
 assert.equal(expired.managedFiles.chargedBytes,'100');
 assert.equal(expired.managedFiles.groups,undefined);
 report('PASS owner and staff projections, paused group and retained usage after expiration');
 if(exportViews)process.stdout.write(JSON.stringify(views)+'\n');
}finally{await db.close();}
