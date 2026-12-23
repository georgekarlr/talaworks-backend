import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {PGlite} from '@electric-sql/pglite';
import {USER_STORAGE_OPERATION_CONTRACT} from '../src/storage/user-storage-operation-contract.ts';

const read=(path:string)=>readFileSync(new URL(path,import.meta.url),'utf8');
const sql=read('../scripts/managed-upload-readiness.sql');
const calls=Object.values(USER_STORAGE_OPERATION_CONTRACT).map(x=>x.publicRpc)
 .filter(name=>!/multipart|output/.test(name));

test('managed upload diagnostic separates group, publication, permission and capacity blockers',async t=>{
 const db=new PGlite();
 t.after(()=>db.close());
 async function report(){
  await db.exec('BEGIN READ ONLY');
  try{
   const {rows}=await db.query<{report:Record<string,unknown>}>(sql);
   assert.equal(rows.length,1);
   assert.doesNotMatch(JSON.stringify(rows),/private-fixture|[a-f0-9]{8}-[a-f0-9]{4}-/);
   return rows[0].report;
  }finally{await db.exec('ROLLBACK');}
 }
 await db.exec(read('managed-pilot-fixture.sql')+`
 CREATE TABLE tw_attachment_http_private.managed_bucket_v1(singleton boolean,bucket_name text);
 CREATE TABLE tw_attachment_http_private.user_storage_proof_key(singleton boolean,key_material text);
 CREATE TABLE tw_identity.attachment_destinations(id uuid,org_id uuid,group_id uuid,mode text,
  quota_bytes bigint,enabled boolean,verified_at timestamptz);
 CREATE TABLE tw_identity.group_attachment_plans(org_id uuid,group_id uuid,destination_id uuid,mode text,slots jsonb);
 CREATE TABLE tw_identity.attachment_rule_versions AS SELECT *,1 AS rule_version FROM tw_identity.group_attachment_plans;
 CREATE TABLE tw_identity.intake_rule_versions(org_id uuid,group_id uuid,version int);
 CREATE FUNCTION tw_identity.storage_retained_capacity_ready_v2(uuid) RETURNS boolean
  LANGUAGE sql AS $$ SELECT EXISTS(SELECT FROM tw_identity.storage_retained_capacity_v2 WHERE enabled) $$;
 `);
 const empty=await report();
 assert.equal(empty.bucketConfigured,false);
 assert.equal(empty.missingSignedCalls,calls.length);
 assert.equal(empty.authenticatedSignedCalls,0);
 assert.equal(empty.managedCleanupSwitches,false);
 assert.deepEqual(empty.closedOrMissingGates,[
  'attachment_downloads_enabled','attachment_pages_enabled','attachment_reservations_enabled',
  'attachment_transfers_enabled','draft_attachment_pages_enabled','file_lifecycle_enabled'
 ]);
 // Disposable stubs let the test exercise effective privileges without signing or transferring.
 for(const name of calls){
  assert.match(name,/^tw_user_storage_[a-z0-9_]+$/);
  await db.exec(`CREATE FUNCTION public.${name}(text,text) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
    REVOKE ALL ON FUNCTION public.${name}(text,text) FROM PUBLIC;
    GRANT EXECUTE ON FUNCTION public.${name}(text,text) TO authenticated;`);
 }
 await db.exec(`
 INSERT INTO tw_attachment_http_private.managed_bucket_v1 VALUES(true,'private-fixture');
 INSERT INTO tw_attachment_http_private.user_storage_proof_key VALUES(true,'private-fixture');
 INSERT INTO fixture VALUES(gen_random_uuid(),gen_random_uuid(),1000);
 INSERT INTO tw_identity.organizations SELECT org,actor,'active' FROM fixture;
 INSERT INTO tw_identity.groups SELECT gen_random_uuid(),org,actor,'private-fixture','paused' FROM fixture;
 INSERT INTO tw_identity.organization_database_quota_v1(org_id,enforcement_enabled,policy_mode)
  SELECT org,true,'files' FROM fixture;
 INSERT INTO tw_identity.attachment_destinations
  SELECT gen_random_uuid(),org_id,id,'talaworks_managed',800,true,now() FROM tw_identity.groups;
 INSERT INTO tw_identity.managed_destination_bindings SELECT id,'b2_native_v4','private-fixture' FROM tw_identity.attachment_destinations;
 INSERT INTO tw_identity.storage_attempt_budget_v2 VALUES(true,3,1000);
 INSERT INTO tw_identity.storage_destination_budget_v2 SELECT id,1,500 FROM tw_identity.attachment_destinations;
 INSERT INTO tw_identity.group_attachment_plans SELECT org_id,group_id,id,mode,'[{}]'::jsonb FROM tw_identity.attachment_destinations;
 INSERT INTO tw_identity.attachment_rule_versions SELECT *,1 FROM tw_identity.group_attachment_plans;
 INSERT INTO tw_identity.intake_rule_versions SELECT org_id,id,1 FROM tw_identity.groups;
 `);
 const paused=await report();
 assert.equal(paused.pausedGroups,1);
 assert.equal(paused.verifiedDestinations,1);
 assert.equal(paused.activeBudgetedDestinations,0);
 assert.equal(paused.pausedBudgetedDestinations,1);
 assert.equal(paused.pausedPublishedPlans,1);
 assert.equal(paused.activePublishedPlans,0);
 assert.equal(paused.missingSignedCalls,0);
 assert.equal(paused.authenticatedSignedCalls,calls.length);
 assert.equal(paused.unexpectedAccess,0);
 assert.equal(paused.proofKeyPresent,true);
 await db.exec(`UPDATE tw_identity.groups SET status='active';
 INSERT INTO tw_identity.storage_retained_capacity_v2 VALUES(true);
 GRANT EXECUTE ON FUNCTION public.tw_user_storage_reserve(text,text) TO PUBLIC;`);
 const active=await report();
 assert.equal(active.activeGroupsWithAllowance,1);
 assert.equal(active.activeBudgetedDestinations,1);
 assert.equal(active.activePublishedPlans,1);
 assert.equal(active.pausedPublishedPlans,0);
 assert.equal(active.retainedCapacityReady,true);
 assert.equal(active.unexpectedAccess,1);
 await db.exec('UPDATE tw_identity.intake_rule_versions SET version=2');
 assert.equal((await report()).activePublishedPlans,0);
 await db.exec('UPDATE fixture SET allowance=799');
 assert.equal((await report()).activeBudgetedDestinations,0);
 await db.exec(`ALTER TABLE tw_identity.data_intake_gate
  ADD COLUMN attachment_cleanup_enabled boolean DEFAULT true,
  ADD COLUMN managed_cleanup_worker_enabled boolean DEFAULT true;
  UPDATE tw_identity.storage_retained_capacity_v2 SET enabled=false;
  UPDATE tw_identity.data_intake_gate SET attachment_transfers_enabled=true;`);
 const partial=await report();
 assert.equal(partial.managedCleanupSwitches,true);
 assert.equal(partial.retainedCapacityReady,false);
 assert.deepEqual(partial.closedOrMissingGates,(empty.closedOrMissingGates as string[]).filter(x=>x!=='attachment_transfers_enabled'));
 await db.exec('DELETE FROM tw_identity.data_intake_gate');
 const missing=await report();
 assert.ok(Array.isArray(missing.closedOrMissingGates));
 assert.equal(missing.closedOrMissingGates.length,9);
});
