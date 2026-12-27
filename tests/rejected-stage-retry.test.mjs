import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
test('rejected stage retry preserves the prior approval and start over resets the path',async()=>{
 const db=new PGlite(),o=id(),g=id(),staff=id(),viewer=id(),citizen=id(),other=id(),waiting=id(),review=id(),complete=id();
 const query=async(sql,args=[])=>(await db.query(sql,args)).rows[0]?.v;
 const actor=a=>db.exec("set test.actor='"+a+"'");
 const base=(key,revision=1)=>({organizationId:o,groupId:g,submissionId:key,expectedRevision:revision});
 const dashboard=read('docs/sql/group-dashboard.sql');
 const migration=read('docs/sql/form-resubmission.sql');
 const retrySql=read('docs/sql/rejected-stage-retry.sql');
 const first=id(),question=id();
 const flow={format:'ordered-v1',forms:[{id:first,stage:id(),title:'Revised form',instructions:'',
  items:[{id:question,kind:'short_text',label:'Name',help:'',required:true,choices:[]}],rules:[],fallback:'review'}]};
 try{
  await db.exec(read('tests/fixtures/connected-outcomes.sql')+'begin;'+read('docs/sql/interactive-runtime.sql')+
   read('docs/sql/connected-outcomes.sql')+read('docs/sql/stage-activity.sql')+dashboard.slice(dashboard.indexOf('create table tw_identity.live_revisions'),dashboard.indexOf('create function pg_temp.tw_patch'))+`
   alter table tw_identity.intake_rule_versions add published_at timestamptz default clock_timestamp();
   alter table tw_identity.data_submissions alter column created_at set default clock_timestamp();
   alter table tw_identity.attachment_reservations add request_key uuid;
   alter table tw_identity.approval_output_rule_versions add slots jsonb,add destination_id uuid;
   create table tw_identity.approval_output_drafts(id uuid,submission_id uuid);
   create table tw_identity.approval_output_reservations(draft_id uuid,released_at timestamptz);
   create table tw_identity.document_edits_v1(id uuid,switched_at timestamptz);
   create table tw_identity.stage_limits_v1(org_id uuid,group_id uuid,principal_id uuid,stage_id uuid,permission text);
   create table tw_identity.queue_titles_v1(org_id uuid,group_id uuid,version int,item_id uuid);
   create function tw_identity.takeover_ready_v1(uuid,int) returns boolean language sql as $$select false$$;
   create function tw_identity.validate_data_values(jsonb,jsonb,boolean) returns void language sql as $$select$$;
   insert into tw_identity.organizations values('${o}','active');
   insert into tw_identity.groups values('${o}','${g}','active','${staff}','Group');
   insert into tw_identity.group_grants values('${o}','${g}','${staff}','Owner'),('${o}','${g}','${viewer}','Viewer');
   insert into tw_identity.intake_rule_versions(org_id,group_id,version,metadata_fields) values('${o}','${g}',1,'[]');
   insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,submitted_at,receipt_id)
    values('${waiting}','${o}','${g}','${citizen}',1,'submitted',now(),gen_random_uuid()),
     ('${review}','${o}','${g}','${other}',1,'submitted',now(),gen_random_uuid()),
     ('${complete}','${o}','${g}','${other}',1,'submitted',now(),gen_random_uuid());
   alter table tw_identity.data_submissions disable trigger case_corrections;
   update tw_identity.data_submissions set interactive_state='{"path":["${first}"],"screen":"review","answers":{"${question}":"Old answer"}}';
   alter table tw_identity.data_submissions enable trigger case_corrections;
   insert into tw_identity.data_case_workflow values('${review}','in_review',null,null),('${complete}','approved','approved',null);
   update tw_identity.intake_rule_versions set interactive_definition='${JSON.stringify(flow)}';
   create function tw_identity.stage_access_v1(s tw_identity.data_submissions,a uuid) returns int language sql as $$
    select case tw_identity.data_staff_role(s.org_id,s.group_id,a) when 'Owner' then 2 when 'Viewer' then 1 else 0 end$$;
   create function tw_identity.data_rule_for_applicant(o uuid,g uuid) returns tw_identity.intake_rule_versions language sql as $$
    select * from tw_identity.intake_rule_versions where org_id=o and group_id=g order by version desc limit 1$$;
   `+dashboard.match(/create function tw_identity.live_version_v1[\s\S]*?\$\$;/)[0]+migration.slice(0,migration.indexOf("select pg_temp.tw_update_patch('flow_command_v1'"))+
   retrySql.slice(0,retrySql.indexOf("select pg_temp.tw_patch('data_staff_command'"))+
   retrySql.match(/select pg_temp.tw_patch\('case_activity_v1'[\s\S]*?\$new\$\);/g).join('\n')+'drop function pg_temp.tw_patch(text,text,text);'+read('docs/sql/application-timeline.sql')+'commit;');
  const timeline=async(key,mode='applicant')=>(await query("select tw_identity.case_activity_v1($1) v",
   [JSON.stringify({...base(key),action:'read',timeline:mode})])).timeline.items;
  const detail=key=>query('select decision v from tw_identity.data_case_workflow where submission_id=$1',[key]);
  const snapshot=key=>query('select interactive_state v from tw_identity.data_submissions where id=$1',[key]);
  const second=id(),q=id();
  flow.forms[0].fallback=second;
  flow.forms[0].outcome={role:'standard',checkpoint:true,independent:false,next:'finish',delivery:'status_only'};
  flow.forms.push({id:second,stage:id(),title:'Permit',instructions:'',items:[{id:q,kind:'short_text',label:'Number',help:'',required:true,choices:[]}],rules:[],fallback:'review'});
  await db.exec(`update tw_identity.intake_rule_versions set interactive_definition='${JSON.stringify(flow)}',repeat_policy='no_repeat';
   update tw_identity.data_submissions set created_at=now()-interval '2 day',submitted_at=now()-interval '2 day',
    interactive_state=interactive_state||'{"nextForm":"${second}"}' where id='${complete}';
   update tw_identity.data_submissions set created_at=now()-interval '1 day',submitted_at=now()-interval '1 day',
    interactive_state='{"entry":"${second}","path":["${second}"],"screen":"review","slots":[],"answers":{"${q}":"Original"}}' where id='${review}';
   insert into tw_identity.stage_visits_v1 values('${o}','${complete}','${review}','${second}');
   update tw_identity.data_case_workflow set state='closed',decision='rejected',closed_at=now() where submission_id='${review}';`);

  const retry=(mode,patch={})=>query("select tw_identity.case_activity_v1($1) v",[JSON.stringify({
   ...base(review),requestId:id(),retry:mode,retryVersion:1,action:'continue',confirm:true,...patch})]);
  await actor(staff);await assert.rejects(retry('stage'));
  await actor(citizen);await assert.rejects(retry('restart'));
  await actor(other);
  await assert.rejects(retry('stage',{submissionId:complete}));
  await assert.rejects(retry('stage',{confirm:false}));
  await assert.rejects(retry('stage',{expectedRevision:2}));
  await assert.rejects(retry('stage',{retryVersion:2}));
  const stage=await retry('stage'),draft=stage.childId;
  assert.equal(stage.childStatus,'draft');
  assert.deepEqual((await timeline(review)).map(i=>[i.stage,i.attempt,i.state]),
    [[1,1,'approved'],[2,1,'rejected'],[2,2,'draft']]);
  await actor(staff);
  assert.deepEqual((await timeline(review,'staff')).map(i=>i.id),[complete,review]);
  assert.deepEqual((await timeline(review)).map(i=>i.id),[complete,review]);
  await actor(citizen);
  await assert.rejects(timeline(review));
  await actor(other);
  assert.equal((await retry('stage')).childId,draft);
  await assert.rejects(retry('restart'));
  assert.deepEqual((await snapshot(draft)).path,[second]);
  assert.deepEqual((await snapshot(draft)).answers,{});
  assert.equal((await snapshot(review)).answers[q],'Original');
  assert.equal(await detail(complete),'approved');
  await db.query("update tw_identity.data_submissions set status='discarded' where id=$1",[draft]);
  await db.exec("update tw_identity.groups set status='paused'");
  await assert.rejects(retry('restart'));
  await db.exec("update tw_identity.groups set status='active'");
  const fresh=(await retry('restart')).childId;
  assert.notEqual(fresh,draft);
  const afterRestart=await timeline(fresh);
  assert.deepEqual(afterRestart.map(i=>[i.application,i.stage,i.attempt]),[[1,1,1],[1,2,1],[2,1,1]]);
  assert.equal(afterRestart.at(-1).kind,'restart');
  assert.equal(afterRestart.some(i=>i.id===draft),false);
  await db.exec(`create or replace function tw_identity.stage_access_v1(s tw_identity.data_submissions,a uuid) returns int
    language sql as $$select case when s.id='${complete}' then 0 else 1 end$$;`);
  await actor(viewer);
  const restricted=await timeline(review,'staff');
  assert.deepEqual(restricted[0],{access:'none'});
  assert.equal(restricted[1].access,'read');
  assert.equal(restricted.length,2);
  await actor(other);
  assert.deepEqual((await snapshot(fresh)).path,[first]);
  assert.equal((await snapshot(fresh)).entry,undefined);
  assert.deepEqual((await snapshot(fresh)).answers,{});
  assert.equal(await detail(complete),'approved');
  assert.equal(await detail(review),'rejected');
 }finally{await db.close();}
});
