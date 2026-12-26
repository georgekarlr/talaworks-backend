import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
test('pending form update, version pinning, ownership and review choice',async()=>{
 const db=new PGlite(),o=id(),g=id(),staff=id(),viewer=id(),citizen=id(),other=id(),waiting=id(),review=id(),complete=id();
 const query=async(sql,args=[])=>(await db.query(sql,args)).rows[0]?.v;
 const actor=a=>db.exec("set test.actor='"+a+"'");
 const info=key=>query("select tw_identity.form_update_info_v1(s,tw_identity.actor()) v from tw_identity.data_submissions s where id=$1",[key]);
 const base=(key,revision=1)=>({organizationId:o,groupId:g,submissionId:key,expectedRevision:revision});
 const update=(key,updateForm,patch={})=>query("select tw_identity.case_activity_v1($1) v",[JSON.stringify({
  ...base(key),action:'continue',confirm:true,targetVersion:2,requestId:id(),updateForm,...patch})]);
 const dashboard=read('docs/sql/group-dashboard.sql');
 const migration=read('docs/sql/form-resubmission.sql');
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
   -- Use the stage permission check from the installed review schema.
   do $fixture$
   declare src text:=pg_get_functiondef('tw_identity.decision_permitted_v1(tw_identity.data_submissions,uuid,text)'::regprocedure);
   begin
    execute replace(src,'begin', 'begin if tw_identity.stage_access_v1(r,a)<>2 then return false;end if;');
   end $fixture$;
   `+migration.slice(0,migration.indexOf("select pg_temp.tw_update_patch('flow_command_v1'"))+
    migration.match(/select pg_temp.tw_update_patch\('decision_permitted_v1'[\s\S]*?\$new\$\);/)[0]+'commit;');
  await actor(staff);
  const detail=key=>query("select tw_identity.data_staff_detail($1,$2,$3) v",[o,g,key]);
  const startReview=key=>query("select tw_identity.data_staff_command($1,$2,$3,1,'start_review','') v",[o,g,key]);
  assert.deepEqual((await detail(waiting)).allowedCommands,['start_review']);
  await db.exec(`insert into tw_identity.live_revisions_v1 values('${o}','${g}',2,1);
    insert into tw_identity.intake_rule_versions(org_id,group_id,version,metadata_fields,repeat_policy)
     values('${o}','${g}',2,'[]','no_repeat');
    update tw_identity.intake_rule_versions set interactive_definition='${JSON.stringify(flow)}' where version=2;`);
  assert.deepEqual(await info(waiting),{phase:'required',version:2});
  assert.deepEqual(await info(complete),{});
  assert.deepEqual((await detail(waiting)).allowedCommands,[]);
  await assert.rejects(startReview(waiting));
  assert.deepEqual(await info(review),{phase:'available',version:2});
  assert.ok((await detail(review)).allowedCommands.includes('approve'));
  await assert.rejects(update(waiting,'start'));
  await assert.rejects(update(complete,'send'));
  await actor(viewer);assert.deepEqual(await info(review),{});await assert.rejects(update(review,'send'));
  await actor(staff);
  await assert.rejects(update(review,'send',{expectedRevision:2}));
  await assert.rejects(update(review,'send',{targetVersion:3}));
  await assert.rejects(update(review,'send',{confirm:false}));
  const sent=await update(review,'send');
  assert.equal(sent.revision,2);assert.equal(sent.messages.length,1);
  await assert.rejects(update(review,'send'));
  assert.deepEqual((await detail(review)).allowedCommands,[]);
  await actor(citizen);
  await assert.rejects(update(review,'start',{expectedRevision:2}));
  const created=await update(waiting,'start'),child=created.childId;
  assert.equal(created.childStatus,'draft');
  assert.equal((await update(waiting,'start')).childId,child);
  const opened=await query('select to_jsonb(s) v from tw_identity.data_submissions s where s.id=$1',[child]);
  assert.equal(opened.rule_version,2);
  assert.deepEqual(opened.interactive_state.answers,{});
  assert.equal((await info(child)).originalId,waiting);
  assert.equal(await query("select interactive_state->'answers'->>($2::text) as v from tw_identity.data_submissions where id=$1",[waiting,question]),'Old answer');
  await actor(staff);assert.equal((await info(waiting)).updatedId,undefined);
  await actor(other);assert.equal((await info(review)).phase,'required');
  const revised=await update(review,'start',{expectedRevision:2});
  assert.ok(revised.childId);
 }finally{await db.close();}
});
