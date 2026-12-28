import {dashboardPatches} from './fixtures/dashboard-patches.mjs';
import {checkAppointments} from './appointments.mjs';
import {checkAnalytics} from './group-analytics.mjs';
import {checkWorkload} from './staff-workload.mjs';
import {rehearsalDb} from './fixtures/rehearsal-db.mjs';
import {readFileSync} from 'node:fs';
import {pgcrypto} from '@electric-sql/pglite/contrib/pgcrypto';
import {createHmac,randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
test('Action center integrated with staged workflow',async()=>{
 const db=await rehearsalDb({extensions:{pgcrypto}}),o=id(),g=id(),staff=id(),viewer=id(),citizen=id(),other=id(),waiting=id(),review=id(),complete=id();
 const query=async(sql,args=[])=>(await db.query(sql,args)).rows[0]?.v;
 const actor=a=>db.exec("set test.actor='"+a+"'");
 try{
  const dashboard=read('docs/sql/group-dashboard.sql');
  await db.exec(read('tests/fixtures/connected-outcomes.sql').replace("'allowedCommands',allowed","'allowedCommands',to_jsonb(allowed)")+'begin;'+read('docs/sql/interactive-runtime.sql')+
   read('docs/sql/connected-outcomes.sql')+read('docs/sql/stage-activity.sql')+
   dashboard.slice(dashboard.indexOf('create table tw_identity.live_revisions'),dashboard.indexOf('create function pg_temp.tw_patch'))+`
   alter table tw_identity.data_submissions add retry_of uuid,add replaces_id uuid,add update_requested_version int;
   alter table tw_identity.intake_rule_versions add published_at timestamptz default now();
   alter table tw_identity.committed_attachments add id uuid default gen_random_uuid(),add committed_at timestamptz default clock_timestamp();
   alter table tw_identity.approval_output_releases add draft_id uuid default gen_random_uuid(),add released_at timestamptz default now();
   alter table tw_identity.attachment_reservations add org_id uuid,add group_id uuid,add applicant_id uuid;
   create table tw_identity.rejected_retention_v1(org_id uuid,group_id uuid,days int,enabled_at timestamptz);
   create table tw_identity.storage_attempts_v2(applicant_reservation_id uuid,mode text,published_at timestamptz,cleaned_at timestamptz,recovery_frozen_at timestamptz);
   create function tw_identity.file_last_unused_v1(uuid) returns timestamptz language sql as $$select '-infinity'::timestamptz$$;
   create function tw_identity.live_version_v1(uuid,uuid,int) returns boolean language sql as $$select true$$;
   create function tw_identity.stage_access_v1(s tw_identity.data_submissions,a uuid) returns int language sql as $$
    select case when a='${staff}' then 2 else 1 end$$;
   create function tw_identity.update_target_v1(s tw_identity.data_submissions) returns int language sql as $$select s.update_requested_version$$;
   create function tw_identity.awaiting_update_v1(s tw_identity.data_submissions) returns boolean language sql as $$select s.update_requested_version is not null$$;
   insert into tw_identity.organizations values('${o}','active');
   insert into tw_identity.groups values('${o}','${g}','active','${staff}','Group');
   insert into tw_identity.group_grants values('${o}','${g}','${staff}','Owner'),('${o}','${g}','${viewer}','Viewer');
   insert into tw_identity.intake_rule_versions(org_id,group_id,version,metadata_fields) values('${o}','${g}',1,'[]'),('${o}','${g}',2,'[]');
   insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,submitted_at,receipt_id)
    values('${waiting}','${o}','${g}','${citizen}',1,'submitted',now(),gen_random_uuid()),
     ('${review}','${o}','${g}','${other}',1,'submitted',now(),gen_random_uuid()),
     ('${complete}','${o}','${g}','${other}',1,'submitted',now(),gen_random_uuid());
   insert into tw_identity.data_case_workflow values('${review}','in_review',null,null),('${complete}','approved','approved',null);
   `+read('docs/sql/action-center.sql')+'commit;');
  const inbox=(patch={})=>query("select public.tw_action_center_v1($1) v",[JSON.stringify({action:'list',...patch})]);
  await checkDeadlines({db,query,actor,staff,viewer,citizen,waiting,o,g,inbox});
  await actor(staff);
  let list=await inbox();
  assert.equal(list.pending,2);
  assert.equal(list.unread,3);
  assert.equal((await inbox({action:'count'})).items.length,0);
  assert.equal((await inbox({action:'read',id:list.items[0].id})).unread,2);
  await assert.rejects(inbox({action:'read_all',stamp:list.stamp}));
  const now=await inbox();
  assert.equal((await inbox({action:'read_all',stamp:now.stamp})).unread,0);
  assert.equal((await inbox({filter:'action'})).matched,2);
  await actor(citizen);
  const own=await inbox();
  assert.equal(own.unread,1);assert.equal(own.items[0].kind,'received');
  await assert.rejects(inbox({action:'read',id:list.items[0].id}));
  await actor(viewer);
  assert.equal((await inbox()).pending,0);
  await actor(other);
  await db.exec(`insert into tw_identity.data_case_events(submission_id,revision,actor_id,state,reason)
    values('${review}',2,'${staff}','in_review','Checking'),('${complete}',2,'${staff}','approved','Done');
    insert into tw_identity.case_messages_v1(org_id,submission_id,author_id,audience,body,request_id)
    values('${o}','${review}','${staff}','staff','Private message',gen_random_uuid());`);
  const received=await inbox();
  assert.equal(received.items.some(i=>i.kind==='message'),true);
  assert.ok(!JSON.stringify(received).includes('Private message'));


  await actor(staff);
  await db.exec(`insert into tw_identity.group_assignments_v1 values('${o}','${g}','${review}','${staff}',now(),1);
   update tw_identity.data_submissions set interactive_state='{"request":"Please update"}' where id='${review}';`);
  assert.equal((await inbox()).pending,1);
  assert.ok((await inbox()).items.find(n=>n.kind==='assigned'));
  await actor(other);
  assert.equal((await inbox({filter:'action'})).items[0].action,'correct');
  const muted=await inbox({action:'settings',muted:['applications','messages']});
  assert.ok(!muted.items.some(i=>i.kind==='message'));
  assert.equal(muted.pending,1);
  await db.exec(`update tw_identity.data_submissions set interactive_state='{}' where id='${review}';`);
  assert.equal((await inbox()).pending,0);
  await actor(staff);
  assert.ok((await inbox()).items.find(n=>n.kind==='corrected'&&n.action==='review'));
  await db.exec(`update tw_identity.data_submissions set update_requested_version=2,updated_at=now() where id='${review}';`);
  assert.equal((await inbox()).pending,1);
  await actor(other);
  assert.equal((await inbox({filter:'action'})).items[0].kind,'update');
  await db.exec(`insert into tw_identity.output_receipts values('${complete}',gen_random_uuid(),1,null);
   insert into tw_identity.approval_output_releases(submission_id) values('${complete}');
   update tw_identity.data_submissions set interactive_state='{"nextForm":"${id()}"}' where id='${complete}';`);
  assert.ok((await inbox()).items.find(i=>i.action==='acknowledge'));
  assert.ok(!(await inbox()).items.find(i=>i.kind==='next'));
  await db.exec('update tw_identity.output_receipts set acknowledged_at=now()');
  assert.ok((await inbox()).items.find(i=>i.kind==='next'&&i.action==='continue'));
  const file=id();
  await db.exec(`update tw_identity.data_case_workflow set decision='rejected',state='closed',closed_at=now() where submission_id='${review}';
   alter table tw_identity.attachment_reservations disable trigger user;
   insert into tw_identity.attachment_reservations(id,submission_id,slot_id,org_id,group_id,applicant_id)
    values('${file}','${review}',gen_random_uuid(),'${o}','${g}','${other}');
   insert into tw_identity.committed_attachments(reservation_id) values('${file}');
   insert into tw_identity.storage_attempts_v2 values('${file}','talaworks_managed',now(),null,null);
   insert into tw_identity.rejected_retention_v1 values('${o}','${g}',5,now());`);
  assert.ok((await inbox()).items.find(i=>i.kind==='expiry'&&i.expires));
  await actor(staff);
  assert.ok((await inbox()).items.find(i=>i.kind==='upload'));
  const key='ad'.repeat(32);
  await db.exec(`begin;
   create schema extensions;create extension pgcrypto with schema extensions;
   create table tw_attachment_http_private.owner_file_key_v1(singleton boolean,material bytea);
   insert into tw_attachment_http_private.owner_file_key_v1 values(true,decode('${key}','hex'));
   create table tw_attachment_http_private.owner_file_nonce_v1(nonce uuid primary key,expires bigint);
   create schema auth;
   create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz,deleted_at timestamptz,is_anonymous boolean,banned_until timestamptz);
   create table tw_identity.principals(id uuid,state text);
   insert into tw_identity.principals values('${staff}','active'),('${citizen}','active');
   insert into auth.users values('${staff}','staff@example.test',now()),('${citizen}','citizen@example.test',now());
   `+read('docs/sql/application-email.sql')+read('docs/sql/application-email-health.sql')+read('docs/sql/application-email-verification.sql')+
    read('docs/sql/action-center-workspaces.sql')+'commit;');
  await actor(staff);
  const staffInbox=await inbox({audience:{role:'staff',organizationId:o}});
  assert.ok(staffInbox.items.length>0);
  assert.ok(staffInbox.items.every(row=>row.audience==='staff'&&row.organizationId===o));
  assert.equal(staffInbox.unread,staffInbox.newCount);
  await actor(citizen);
  const applicantInbox=await inbox({audience:{role:'applicant'}});
  assert.ok(applicantInbox.items.length>0);
  assert.ok(applicantInbox.items.every(row=>row.audience==='applicant'));
  await assert.rejects(inbox({audience:{role:'staff',organizationId:o}}));
  await actor(staff);
  const signed=async(action,patch={})=>{
   const body=JSON.stringify({action,expires:Math.floor(Date.now()/1000)+40,nonce:id(),...patch});
   const mac=createHmac('sha256',Buffer.from(key,'hex')).update('talaworks-mail-v1\n'+body).digest('hex');
   return query('select public.tw_notice_mail_v1($1,$2) v',[body,mac]);
  };
  await checkWorkload({db,read,query,signed,actor,staff,viewer,citizen,waiting,o,g,inbox});
  await checkAnalytics({db,read,query,actor,staff,viewer,citizen,o,g});
  await checkAppointments({db,read,query,actor,staff,viewer,citizen,waiting,o,g,inbox});
  const preferences=email=>inbox({action:'settings',mailPrefs:true,muted:['messages'],email});
  await assert.rejects(query("select public.tw_notice_mail_v1('{}',repeat('0',64)) v"));
  await assert.rejects(preferences(['staff.invalid']));
  assert.deepEqual((await preferences(['staff.messages'])).email,['staff.messages']);
  assert.equal('email' in await inbox({action:'settings',muted:[]}),false);
  assert.deepEqual((await inbox({mailPrefs:true})).email,['staff.messages']);
  await actor(citizen);
  assert.deepEqual((await inbox({mailPrefs:true})).email,[]);
  assert.equal((await preferences(['applicant.messages','applicant.applications'])).mailReady,false);
  assert.equal((await signed('scan')).status,'verify');
  assert.equal((await signed('scan')).status,'paused');
  await signed('verify_failed',{outcome:'auth_535'});
  assert.equal(await query('select last_failure v from tw_identity.notice_email_start_v1'),'auth_535');
  await signed('verified');
  assert.equal((await inbox({mailPrefs:true})).mailReady,true);
  await signed('scan');
  assert.equal((await signed('claim')).status,'idle');
  const message=async employee=>db.exec(`insert into tw_identity.case_messages_v1(org_id,submission_id,author_id,audience,body,request_id)
    values('${o}','${waiting}','${employee?staff:citizen}','${employee?'staff':'applicant'}','Secret answer',gen_random_uuid())`);
  await message(true);
  await signed('scan');
  const firstJob=await signed('claim');
  assert.equal(firstJob.to,'citizen@example.test');
  assert.equal(firstJob.kind,'message');
  assert.ok(!JSON.stringify(firstJob).includes('Secret answer'));
  assert.equal((await signed('claim')).status,'idle');
  await assert.rejects(signed('finish',{job:firstJob.job,token:id(),result:'accepted'}));
  await signed('finish',{job:firstJob.job,token:firstJob.token,result:'retry'});
  assert.equal((await signed('claim')).status,'idle');
  await db.exec("update tw_identity.notice_email_jobs_v1 set next_at=now()");
  const retry=await signed('claim');
  assert.equal(retry.job,firstJob.job);
  assert.notEqual(retry.token,firstJob.token);
  await signed('finish',{job:retry.job,token:retry.token,result:'accepted'});
  await signed('scan');
  assert.equal((await signed('claim')).status,'idle');
  await message(true);await signed('scan');await preferences([]);
  assert.equal((await signed('claim')).status,'idle');
  await message(false);await signed('scan');
  const assigned=await signed('claim');
  assert.equal(assigned.to,'staff@example.test');
  await signed('finish',{job:assigned.job,token:assigned.token,result:'uncertain'});
  await message(false);await signed('scan');
  await db.exec(`update auth.users set email_confirmed_at=null where id='${staff}'`);
  assert.equal((await signed('claim')).status,'idle');
  await db.exec(`update auth.users set email_confirmed_at=now() where id='${staff}'`);
  await message(false);await signed('scan');
  await actor(staff);
  await db.exec(`delete from tw_identity.group_grants where principal_id='${staff}'`);
  assert.equal((await signed('claim')).status,'idle');
  assert.equal((await inbox()).all,0);
 }finally{await db.close()}
});
// Reuse the staged case fixture and the actual queue and dashboard procedures.
async function checkDeadlines({db,query,actor,staff,viewer,citizen,waiting,o,g,inbox}){
 const dashboard=read('docs/sql/group-dashboard.sql'),queue=read('docs/sql/submission-workspace.sql');
 const base=dashboard.slice(dashboard.indexOf('create function tw_identity.group_dashboard_v1'),dashboard.indexOf('create function public.tw_group_dashboard_v1'))
   +dashboardPatches(read('docs/sql/stage-permissions.sql'),'restrict_stage');
 await db.exec('begin; create schema tw_attachment_http_private;'+queue.slice(0,queue.indexOf('do $$'))+base+
  queue.slice(queue.indexOf('create function tw_identity.queue_fields'))+
  dashboardPatches(read('docs/sql/rejected-file-reuse.sql'),'tw_patch')+
  dashboardPatches(read('docs/sql/form-resubmission.sql'),'tw_update_patch')+`
  alter table tw_identity.audit add group_revision int;
  create function tw_identity.database_quota_scope_v1() returns text[] language sql as $$select array['queue_titles_v1','stage_limits_v1']$$;
  create function tw_identity.account_database_quota_v1() returns trigger language plpgsql as $$begin perform array['queue_titles_v1','stage_limits_v1']; return null;end$$;
  create function tw_identity.deny_unmetered_database_truncate_v1() returns trigger language plpgsql as $$begin raise exception 'Denied';end$$;
  create function tw_identity.takeover_ready_v1(uuid,integer) returns boolean language sql as $$select false$$;
  create function tw_identity.group_directory_summary(uuid,uuid,uuid) returns jsonb language sql as $$
   select jsonb_build_object('revision',revision,'myRole',preset,'status',status)
    from tw_identity.groups g join tw_identity.group_grants k on k.group_id=g.id where g.org_id=$1 and g.id=$2 and k.principal_id=$3
  $$;
  `+read('docs/sql/stage-deadlines.sql')+'commit;');
 const rule={days:2,week:[1,2,3,4,5],holidays:['2027-01-04'],pause:true,remind:1,escalate:1};
 const board=patch=>query("select tw_identity.group_dashboard_v1($1) v",[JSON.stringify({organizationId:o,groupId:g,action:'queue',...patch})]);
 const change={action:'deadlines',version:2,groupRevision:1,stage:'default',confirm:true,rule};
 const due=pauses=>query("select tw_identity.processing_due_v1('2027-01-01',$1,$2)::text v",[rule,pauses]);
 assert.equal(await due('{}'),'2027-01-06');
 assert.equal(await due('{[2027-01-05,2027-01-07)}'),'2027-01-08');
 await actor(viewer);
 await assert.rejects(board(change));
 assert.equal((await board()).targets,undefined);
 await actor(staff);
 for(const patch of [{week:[]},{days:366},{holidays:['2027-02-30']},{escalate:-1}]){
  await assert.rejects(board({...change,rule:{...rule,...patch}}));
 }
 await assert.rejects(board({...change,stage:id()}));
 assert.equal((await board(change)).revision,2);
 await assert.rejects(board(change));
 assert.deepEqual((await board()).targets[0].rule,rule);
 assert.equal((await board()).cases[0].deadline,null);
 await db.exec('begin;');
 try{
  await db.exec(`update tw_identity.stage_deadlines_v1 set effective_at=now()-interval '30 days';
   update tw_identity.data_submissions set submitted_at=now()-interval '15 days' where id='${waiting}';`);
  const late=await board({bucket:'overdue'});
  assert.equal(late.counts.overdue,1);assert.equal(late.matched,1);
  assert.equal(late.cases[0].deadline.state,'overdue');
  assert.ok((await inbox()).items.some(n=>n.kind==='escalated'));
  await actor(viewer);
  assert.ok(!(await inbox()).items.some(n=>['overdue','escalated'].includes(n.kind)));
  await actor(citizen);
  assert.ok((await inbox()).items.some(n=>n.kind==='overdue'));
  const activity=await query('select tw_identity.case_activity_v1($1) v',[{
   action:'read',organizationId:o,groupId:g,submissionId:waiting
  }]);
  assert.deepEqual(activity.deadline,late.cases[0].deadline);
  assert.equal(activity.deadline.escalation,undefined);
  await actor(staff);
  await db.exec(`update tw_identity.data_submissions set interactive_state='{"request":"Change"}' where id='${waiting}'`);
  assert.equal((await board({bucket:'overdue'})).matched,0);
  assert.equal((await board()).cases.find(c=>c.id===waiting).deadline.state,'paused');
  await db.exec(`update tw_identity.data_submissions set interactive_state='{}',submitted_at=now() where id='${waiting}';
    update tw_identity.stage_deadlines_v1 set rule=rule||'{"remind":15}';`);
  assert.ok((await inbox()).items.some(n=>n.kind==='due_soon'&&n.submissionId===waiting));
  await db.exec(`insert into tw_identity.group_assignments_v1 values('${o}','${g}','${waiting}','${viewer}',now(),1)`);
  assert.ok(!(await inbox()).items.some(n=>n.kind==='due_soon'&&n.submissionId===waiting));
  await db.exec(`insert into tw_identity.data_case_workflow values('${waiting}','approved','approved',null)`);
  assert.equal((await board()).cases.find(c=>c.id===waiting).deadline,null);
 }finally{await db.exec('rollback;')}
}
