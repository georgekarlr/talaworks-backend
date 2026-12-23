import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {PGlite} from '@electric-sql/pglite';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';
import {planCentralManagedGroups} from '../src/storage/managed-group-plan.ts';

const read=(path:string)=>readFileSync(new URL(path,import.meta.url),'utf8');
const sql=(name:string)=>read('../docs/sql/'+name+'.sql');
function part(name:string,start:string,end:string){
 const source=sql(name),a=source.indexOf(start),b=source.indexOf(end,a);
 assert.ok(a>=0&&b>a);
 return source.slice(a,b);
}

test('one fixed bucket isolates organizations and group destinations without enabling transfers',async t=>{
 const db=new PGlite();
 t.after(()=>db.close());
 await db.exec([
  'BEGIN;',read('managed-pilot-fixture.sql'),
  part('d2-attachment-planning-candidate','create table tw_identity.attachment_destinations(','create table tw_identity.group_attachment_plans('),
  part('d2-managed-binding-candidate','create function tw_identity.guard_managed_binding()', 'create or replace function tw_identity.guard_byos_registration()'),
  part('managed-file-capacity','CREATE FUNCTION tw_identity.stage_managed_group_v1','-- Counts and logical bytes only.'),
  sql('20261217185634_managed_storage_inventory_v1'),sql('central-managed-bucket'),'COMMIT;'
 ].join('\n'));
 const bucket='tw_attachment_http_private.managed_bucket_v1';
 const inventorySql=read('../scripts/central-managed-inventory.sql');
 const stage=(org:string,group:string,dest:string)=>db.query(
  'select tw_attachment_http_private.stage_central_group_v1($1,$2,$3,1000,1,500,5,2500)',[org,group,dest]);
 const org=randomUUID(),other=randomUUID(),a=randomUUID(),b=randomUUID(),c=randomUUID();
 const d1=randomUUID(),d2=randomUUID(),d3=randomUUID();
 const accountId='sample-account',bucketId='sample-bucket';
 for(const o of [org,other]){
  await db.query('insert into fixture values(gen_random_uuid(),$1,2000)',[o]);
  await db.query("insert into tw_identity.organizations values($1,gen_random_uuid(),'active')",[o]);
  await db.query("insert into tw_identity.organization_database_quota_v1(org_id,enforcement_enabled,policy_mode) values($1,true,'files')",[o]);
 }
 for(const [o,g] of [[org,a],[org,b],[other,c]])
  await db.query("insert into tw_identity.groups values($1,$2,gen_random_uuid(),'Records','active')",[g,o]);
 await assert.rejects(stage(org,a,d1),/no rows/);
 assert.deepEqual((await db.query(inventorySql)).rows,[]);
 const setup='insert into '+bucket+'(account_id,bucket_id,bucket_name) values($1,$2,$3)';
 await db.query(setup,[accountId,bucketId,'example-files']);
 await assert.rejects(db.query(setup,[accountId,'another','another-bucket']),/duplicate key/);
 for(const command of ['delete from '+bucket,'truncate '+bucket,"update "+bucket+" set bucket_id='other'"])
  await assert.rejects(db.query(command),/requires a migration/);
 for(const role of ['anon','authenticated','service_role']){
  await db.exec('set role '+role);
  await assert.rejects(db.query('select * from '+bucket),/permission denied/);
  await assert.rejects(db.query(inventorySql),/permission denied/);
  await assert.rejects(stage(org,a,d1),/permission denied/);
  await db.exec('reset role');
 }
 await assert.rejects(stage(other,a,d1),/Group unavailable/);
 await db.query("update tw_identity.groups set status='paused' where id=$1",[c]);
 await assert.rejects(stage(other,c,d3),/Group unavailable/);
 await db.query("update tw_identity.groups set status='active' where id=$1",[c]);
 await db.query('update fixture set allowance=null where org=$1',[other]);
 await assert.rejects(stage(other,c,d3),/Current paid allowance required/);
 await db.query('update fixture set allowance=2000 where org=$1',[other]);
 for(const [acct,id] of [['foreign',bucketId],[accountId,'foreign']])
  await assert.rejects(db.query('select tw_identity.stage_managed_group_v1($1,$2,$3,$4,$5,1000,1,500,5,2500)',
   [org,a,d1,acct,id]),/scope mismatch/);
 assert.equal((await db.query('select * from tw_identity.attachment_destinations')).rows.length,0);
 // Try substituting another organization's prefix at the binding table itself.
 const rogue=randomUUID();
 await db.query("insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes) values($1,$2,$3,'talaworks_managed','Example',1)",[rogue,org,a]);
 const foreign=destinationFingerprint('talaworks_managed',{accountId,bucketId,destinationId:rogue,prefix:'org-'+other+'/'});
 await assert.rejects(db.query("insert into tw_identity.managed_destination_bindings values($1,'b2_native_v4',$2)",[rogue,foreign]),/scope mismatch/);
 await db.query('delete from tw_identity.attachment_destinations where id=$1',[rogue]);
 await stage(org,a,d1);await stage(org,b,d2);await stage(other,c,d3);
 await db.exec('BEGIN READ ONLY');
 const {inventory}=(await db.query<{inventory:unknown}>(inventorySql)).rows[0];
 await db.exec('COMMIT');
 const {scopes}=planCentralManagedGroups(inventory);
 assert.doesNotMatch(JSON.stringify(scopes),/sample-account|sample-bucket|fingerprint|example-files/);
 assert.equal(scopes.length,3);
 assert.deepEqual(scopes.map(s=>s.namePrefix).sort(),[
  'org-'+org+'/'+d1+'/','org-'+org+'/'+d2+'/','org-'+other+'/'+d3+'/'
 ].sort());
 assert.equal((await db.query('select * from tw_identity.attachment_destinations where enabled or verified_at is not null')).rows.length,0);
 await assert.rejects(db.exec('BEGIN;\n'+sql('central-managed-bucket')+'\nCOMMIT;'),/Reconcile existing/);
 await db.exec('ROLLBACK');
});
