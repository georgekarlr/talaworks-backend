import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';

const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
// Portable fixture for the new helpers. The final fail-closed replacements
// require the entire installed intake and storage function chain.
test('stage requests, shared entries, author scope and approval review revisions',async()=>{
 const db=new PGlite(),o=id(),g=id(),sid=id(),staff=id(),applicant=id(),viewer=id(),dst=id(),draft=id();
 const actor=a=>db.exec("set test.actor='"+a+"'");
 const template={slotId:id(),minFiles:0,maxFiles:3,maxBytes:100000,label:'Evidence',allowedMimeTypes:['application/pdf']};
 const run=async(expr,args=[])=>(await db.query('select '+expr+' as v from tw_identity.data_submissions s',args)).rows[0].v;
 const request=body=>run('tw_identity.follow_request_v1(s,$1)',[JSON.stringify(body)]);
 const add=body=>run('tw_identity.contribution_v1(s,tw_identity.actor(),$1)',[JSON.stringify(body)]);
 const pending=slot=>run('tw_identity.follow_pending_v1(s,$1)',[slot]);
 const save=patch=>db.query('update tw_identity.data_submissions set interactive_state=interactive_state||$1::jsonb,revision=revision+1',[JSON.stringify(patch)]);
 try{
  await db.exec(read('tests/fixtures/connected-outcomes.sql')+`
   alter table tw_identity.data_submissions add interactive_state jsonb default '{}',add update_requested_version int;
   alter table tw_identity.attachment_reservations add applicant_id uuid,add rule_version int;
   create table tw_identity.approval_output_drafts(id uuid,submission_id uuid,case_revision int,revision int);
   create table tw_identity.approval_output_reservations(draft_id uuid,released_at timestamptz,committed_at timestamptz,cleanup_requested_at timestamptz);
   create table tw_identity.storage_attempts_v2(applicant_reservation_id uuid,mode text,published_at timestamptz);
   create function tw_identity.awaiting_update_v1(tw_identity.data_submissions) returns boolean language sql as $$select $1.update_requested_version is not null$$;
   create function tw_identity.live_version_v1(uuid,uuid,int) returns boolean language sql as $$select true$$;
   create function tw_identity.stage_access_v1(tw_identity.data_submissions,uuid) returns int language sql as $$select 2$$;
   insert into tw_identity.groups values('${o}','${g}','active','${staff}','Test');
   insert into tw_identity.group_grants values('${o}','${g}','${staff}','Owner'),('${o}','${g}','${viewer}','Viewer');
   insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status)
    values('${sid}','${o}','${g}','${applicant}',1,'submitted');
   insert into tw_identity.data_case_workflow values('${sid}','in_review',null,null);
   insert into tw_identity.approval_output_drafts values('${draft}','${sid}',1,1);
  `+read('docs/sql/stage-follow-ups.sql').split('create function pg_temp.tw_patch')[0]);
  await actor(viewer);
  await assert.rejects(add({label:'Result',answer:'No'}));
  await actor(staff);
  const more={questions:['Reference?'],files:['Photo']};
  await assert.rejects(request(more),/unavailable/);
  await db.exec(`insert into tw_identity.attachment_destinations values('${o}','${g}','${dst}','talaworks_managed',true,now());
    insert into tw_identity.group_attachment_plans values('${o}','${g}','talaworks_managed','${JSON.stringify([template])}','${dst}');
    insert into tw_identity.attachment_rule_versions values('${o}','${g}',1,'${JSON.stringify([template])}','talaworks_managed','${dst}');`);
  await assert.rejects(request({questions:['Number',' number '],files:[]}),/duplicate/);
  await assert.rejects(add({label:'Result',file:true,staff:false}),/Invalid/);
  const entry=await add({label:'Inspection',answer:'Complete',file:true}),followUp=await request(more);
  const slot=followUp.files[0].slotId,res=id();
  assert.equal(followUp.files[0].maxFiles,1);
  assert.notEqual(slot,template.slotId);
  await save({contributions:[entry],request:'More details',followUp});
  assert.equal(await pending(entry.slot.slotId),true);
  assert.equal(await pending(slot),false);
  await actor(applicant);
  assert.equal(await pending(entry.slot.slotId),false);
  assert.equal(await pending(slot),true);
  assert.equal((await add({label:'Note',answer:'Sent'})).staff,false);
  const answer=v=>run('tw_identity.follow_answer_v1(s,$1)',[JSON.stringify(v)]);
  await assert.rejects(answer(['  ']),/answers/);
  await db.exec(`insert into tw_identity.attachment_reservations values('${res}','${sid}','${slot}',null,null,'${applicant}',1);
   insert into tw_identity.committed_attachments values('${res}');
   insert into tw_identity.storage_attempts_v2 values('${res}','talaworks_managed',null);`);
  await assert.rejects(answer(['123']),/uploads/);
  await db.exec('update tw_identity.storage_attempts_v2 set published_at=now()');
  assert.deepEqual((await answer(['123'])).answers,['123']);
  assert.equal(await run('(select case_revision from tw_identity.approval_output_drafts)'),2);
  await db.exec("update tw_identity.data_case_workflow set state='approved',decision='approved'");
  assert.equal(await pending(slot),false);
  await assert.rejects(add({label:'Late',answer:'No'}),/unavailable/);
 }finally{await db.close();}
});
