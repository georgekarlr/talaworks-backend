import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';

// Runs inside the integrated workflow fixture's rollback boundary.
export async function checkStaffFeed({db,read,actor,viewer,citizen,staff,inbox}){
 const [org,other,group,second,stage,form]=Array.from({length:6},()=>id());
 const scope=read('docs/sql/20261228194439-scope-action-center.sql');
 const start=scope.indexOf('CREATE FUNCTION tw_identity.scoped_notice_feed_v1');
 assert.ok(start>0);
 await db.exec(read('tests/fixtures/staff-feed-access.sql')+scope.slice(start));
 const addOrg=async(o,g)=>{
  await db.exec(`
   insert into tw_identity.organizations values('${o}','active','${staff}');
   insert into tw_identity.memberships(org_id,principal_id,status) values
    ('${o}','${viewer}','active'),('${o}','${staff}','active');
   insert into tw_identity.organization_database_quota_v1 values('${o}',0);
   insert into tw_terms_v2.targets values('${o}','base','TW_ANNUAL',0),('${o}','seat','TW_STAFF',0);
   insert into tw_terms_v2.periods select scope_id,target_id,now()-interval '1 day',now()+interval '1 day',now()-interval '1 day'
    from tw_terms_v2.targets where scope_id='${o}';
   insert into tw_identity.groups values('${o}','${g}','active','${staff}','Synthetic office');
   insert into tw_identity.group_grants values('${o}','${g}','${viewer}','Viewer');
   insert into tw_identity.intake_rule_versions(org_id,group_id,version,metadata_fields,interactive_definition)
    values('${o}','${g}',1,'[]','{"forms":[{"id":"${form}","stage":"${stage}","title":"Intake","items":[]}]}');
   insert into tw_identity.data_submissions(org_id,group_id,applicant_id,rule_version,status,submitted_at,receipt_id,interactive_state)
    values('${o}','${g}','${citizen}',1,'submitted',now(),gen_random_uuid(),'{"path":["${form}"]}');
  `);
 };
 await addOrg(org,group);
 await addOrg(other,second);
 await actor(viewer);
 const list=o=>inbox({audience:{role:'staff',organizationId:o}});
 const feed=async(role='staff',o=org)=> (await db.query(`
  select * from tw_identity.scoped_notice_feed_v1($1,$2,$3) order by key_id`,[viewer,role,o])).rows;
 const before=await list(org);
 assert.equal(before.matched,1);
 assert.equal(before.pending,0);
 const both=await feed(null,null);
 assert.deepEqual(new Set(both.map(x=>x.org)),new Set([org,other]));
 const reference=await feed();
 // Count membership evaluations in this transaction only on a disposable native server.
 const native=!!process.env.TALAWORKS_TEST_PG_BIN;
 if(native)await db.exec("set local track_functions='all'");
 const calls=async()=>Number((await db.query(
  "select coalesce(pg_stat_get_xact_function_calls('tw_identity.member_of(uuid,uuid)'::regprocedure),0) as n"
 )).rows[0].n);
 const sample=async()=>{
  const times=[];
  for(let i=0;i<(native?13:2);i++){
   const begin=performance.now();
   const rows=await feed();
   if(i>=2)times.push(performance.now()-begin);
   assert.deepEqual(rows,reference);
  }
  return times.sort((a,b)=>a-b)[5];
 };
 const single=await sample();
 await db.exec('savepoint single_group');
 await db.exec(read('docs/sql/action-center-membership.sql'));
 const singleOptimized=await sample();
 if(single)console.log('Staff feed, one group, median ms',single.toFixed(2),singleOptimized.toFixed(2));
 assert.deepEqual(await list(org),before);
 assert.deepEqual(await feed(null,null),both);
 await db.exec('rollback to single_group;release single_group');
 await db.exec(`
   with added as (
    insert into tw_identity.groups(org_id,id,status,owner_id,name)
    select '${org}',gen_random_uuid(),'active','${staff}','Additional office' from generate_series(1,63)
    returning org_id,id
   ) insert into tw_identity.group_grants select org_id,id,'${viewer}','Viewer' from added;
   analyze tw_identity.groups; analyze tw_identity.group_grants;`);
 const countForFeed=async()=>{
  const start=await calls();
  assert.deepEqual(await feed(),reference);
  return (await calls())-start;
 };
 const beforeCalls=native?await countForFeed():0;
 const baseline=await sample();
 await db.exec(read('docs/sql/action-center-membership.sql'));
 const optimized=await sample();
 if(native){
  const afterCalls=await countForFeed();
  console.log('Membership calls per 64-group feed',beforeCalls,afterCalls);
  assert.equal(afterCalls,1);
  assert.ok(beforeCalls>afterCalls);
 }
 if(baseline)console.log('Staff feed, 64 groups, median ms',baseline.toFixed(2),optimized.toFixed(2));
 assert.deepEqual(await list(org),before);
 const deny=async()=>{
  await db.exec('savepoint no_access');
  await assert.rejects(list(org),{code:'42501'});
  await db.exec('rollback to no_access;release no_access');
  assert.deepEqual(await feed(),[]);
  assert.deepEqual((await feed(null,null)).map(x=>x.org),[other]);
  assert.equal((await list(other)).matched,1);
 };
 for(const change of [
  "update tw_identity.memberships set status='revoked' where org_id=$1 and principal_id=$2",
  "update tw_terms_v2.periods set ends_at=now()-interval '1 hour' where scope_id=$1 and target_id='seat'",
  "update tw_terms_v2.periods set ends_at=now()-interval '1 hour' where scope_id=$1 and target_id='base'",
  "update tw_identity.organizations set status='paused' where id=$1"
 ]){
  await db.exec('savepoint restore_access');
  await db.query(change,change.includes('$2')?[org,viewer]:[org]);
  await deny();
  await db.exec('rollback to restore_access;release restore_access');
  assert.deepEqual(await list(org),before);
 }
 for(const change of [
  `delete from tw_identity.group_grants where group_id='${group}'`,
  `update tw_identity.group_grants set preset='Owner' where group_id='${group}'`,
  `update tw_identity.groups set status='archived' where id='${group}'`,
  `insert into tw_identity.stage_limits_v1 values('${org}','${group}','${viewer}','${stage}','none')`
 ]){
  await db.exec('savepoint restore_grant;'+change);
  assert.equal((await list(org)).matched,0);
  assert.deepEqual(await feed(),[]);
  assert.equal((await list(other)).matched,1);
  await db.exec('rollback to restore_grant;release restore_grant');
 }
 assert.deepEqual(await feed('applicant',null),[]);
 // A viewer who applies in a second group keeps that receipt on the applicant side only.
 await db.query('update tw_identity.data_submissions set applicant_id=$1 where group_id=$2',[viewer,second]);
 assert.equal((await list(other)).matched,0);
 assert.deepEqual((await feed('applicant',null)).map(r=>[r.org,r.audience]),[[other,'applicant']]);
 assert.equal((await feed(null,null)).filter(r=>r.org===other).length,1);
 await db.query("update tw_identity.memberships set status='revoked' where org_id=$1 and principal_id=$2",[other,viewer]);
 assert.deepEqual((await feed('applicant',null)).map(r=>r.org),[other]);
 assert.deepEqual(await list(org),before);
}
