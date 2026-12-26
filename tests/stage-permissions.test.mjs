import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import {test} from 'node:test';

test('stage limits only narrow group grants, redact earlier steps and isolate applicants',async()=>{
 const db=new PGlite();
 const sql=readFileSync(new URL('../docs/sql/stage-permissions.sql',import.meta.url),'utf8');
 const [o,g,user,owner,viewer,app,first,last,secret,a,b,f,h]=Array.from({length:13},()=>id());
 const metadata=JSON.stringify({forms:[{stage:a,id:f,title:'Private'},{stage:b,id:h,title:'Review'}]});
 const check=async (actor=user)=> (await db.query(
  'select tw_identity.review_steps_v1(s,$1) steps,tw_identity.stage_access_v1(s,$1) access from tw_identity.data_submissions s where id=$2',[actor,last])).rows[0];
 try{
  await db.exec(`create schema tw_identity;create role authenticated;create role anon;create role service_role;
   set search_path=tw_identity;
   create table group_grants(org_id uuid,group_id uuid,principal_id uuid,preset text);
   create table data_submissions(id uuid,org_id uuid,group_id uuid,applicant_id uuid,rule_version integer,interactive_state jsonb,status text,created_at int);
   create table intake_rule_versions(org_id uuid,group_id uuid,version integer,interactive_definition jsonb);
   create table stage_visits_v1(source_id uuid,child_id uuid);
   create table data_case_workflow(submission_id uuid,state text);
   begin;${sql.split('-- Fail atomically')[0].replace(/create trigger[^;]+;/g,'')}commit;
   insert into group_grants values('${o}','${g}','${user}','Processor'),('${o}','${g}','${owner}','Owner'),('${o}','${g}','${viewer}','Viewer');
   insert into intake_rule_versions values('${o}','${g}',1,'${metadata}');
   insert into data_submissions values
   ('${first}','${o}','${g}','${app}',1,'{"path":["${f}"]}','submitted',1),
   ('${last}','${o}','${g}','${app}',1,'{"path":["${h}"]}','submitted',2),
   ('${secret}','${o}','${g}','${id()}',1,'{"path":["${h}"]}','submitted',3);
   insert into stage_visits_v1 values('${first}','${last}'),('${last}','${secret}');`);
  assert.equal((await check(id())).access,0);
  assert.equal((await check(viewer)).access,1);
  assert.deepEqual((await check()).steps.map(s=>s.access),['process','process']);
  await db.exec(`insert into stage_limits_v1 values('${o}','${g}','${user}','${a}','read')`);
  assert.deepEqual((await check()).steps.map(s=>s.access),['read','process']);
  await db.exec("update stage_limits_v1 set permission='none'");
  assert.deepEqual((await check()).steps[0],{access:'none'});
  assert.equal((await check()).access,2);
  await db.exec(`update data_submissions set interactive_state='{"path":["${f}","${h}"]}' where id='${last}'`);
  assert.equal((await check()).access,0);
  assert.equal((await check(owner)).access,2);
  await db.exec('delete from stage_limits_v1');
  assert.equal((await check()).access,2);
 }finally{await db.close()}
});
