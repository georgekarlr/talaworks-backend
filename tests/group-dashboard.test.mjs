import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
test('workspace access, revisions, assignment races and elastic capacity',async()=>{
 const db=new PGlite(),o=id(),g=id(),a=id(),worker=id(),guest=id(),s=id(),d=id(),draft=id();
 const file=read('docs/sql/group-dashboard.sql');
 const section=(from,to)=>file.slice(file.indexOf(from),file.indexOf(to));
 const actor=v=>db.exec("set test.actor='"+v+"'");
 const call=async(p={})=>(await db.query("select public.tw_group_dashboard_v1($1) r",[JSON.stringify({
  organizationId:o,groupId:g,groupRevision:1,action:'read',...p})])).rows[0].r;
 try{
 await db.exec(read('tests/fixtures/connected-outcomes.sql')+`
 create schema tw_attachment_http_private;
 create function tw_identity.destination_accepts_new_files(uuid) returns boolean language sql as $$select true$$;
 alter table tw_identity.organizations add owner_id uuid;
 alter table tw_identity.attachment_destinations add primary key(id),add quota_bytes bigint;
 alter table tw_identity.attachment_reservations add destination_id uuid,add expected_bytes bigint;
 alter table tw_identity.data_submissions add interactive_state jsonb;
 alter table tw_identity.intake_rule_versions add instructions text default '', add published_at timestamptz default now(),add interactive_definition jsonb;
 alter table tw_identity.audit add created_at timestamptz default now(),add subject_principal_id uuid,add group_revision int;
 create table tw_identity.group_intake_settings(org_id uuid,group_id uuid,eligibility_mode text);
 create table tw_identity.group_applicants(org_id uuid,group_id uuid);
 create table tw_identity.case_messages_v1(submission_id uuid,author_id uuid,sent_at timestamptz);
 create table tw_identity.stage_visits_v1(source_id uuid);
 create table tw_identity.approval_output_reservations(destination_id uuid,expected_bytes bigint,released_at timestamptz);
 create table tw_identity.organization_database_quota_v1(org_id uuid,additional_gb int,enforcement_enabled boolean,policy_mode text);
 create table tw_attachment_http_private.owner_files_v1(org_id uuid,state text,bytes bigint);
 create table tw_identity.storage_attempt_budget_v2(singleton boolean,max_held_bytes bigint);
 create table tw_identity.storage_destination_budget_v2(destination_id uuid,max_held_bytes bigint);
 create function tw_identity.destination_charged_bytes(uuid) returns numeric language sql as $$
  select coalesce(sum(expected_bytes),0) from tw_identity.attachment_reservations where destination_id=$1 and released_at is null$$;
 create function tw_billing_private.paid_managed_bytes_v3(uuid,int) returns bigint language sql as $$select 5000000::bigint$$;
 create function tw_identity.group_directory_summary(uuid,uuid,uuid) returns jsonb language plpgsql as $$
 declare r text:=tw_identity.data_staff_role($1,$2,$3);
 begin if r is null then raise exception 'No access'; end if;
 return (select jsonb_build_object('myRole',r,'revision',revision,'status',status) from tw_identity.groups where id=$2);end $$;
 create function tw_identity.data_case_state(uuid) returns jsonb language sql as $$select '{"state":"received"}'::jsonb$$;
 create function tw_identity.group_intake_detail(uuid,uuid) returns jsonb language sql as $$select '{"eligibilityMode":"open_authenticated","applicantPrincipalIds":[]}'::jsonb$$;
 create function tw_identity.intake_policy_command_v1(jsonb) returns jsonb language sql as $$select '{"policy":{"mode":"always"}}'::jsonb$$;
 create function tw_identity.group_intake_command(uuid,uuid,int,text,jsonb) returns void language sql as $$update tw_identity.groups set revision=revision+1 where id=$2$$;
 create function tw_identity.publish_data_rules(uuid,uuid,int,text) returns void language sql as $$
 insert into tw_identity.intake_rule_versions(org_id,group_id,version,interactive_definition) select $1,$2,2,definition from tw_identity.form_design_v1;
 update tw_identity.groups set revision=revision+1 where id=$2$$;
 insert into tw_identity.organizations values('${o}','active','${a}');
 insert into tw_identity.groups values('${o}','${g}','active','${a}','Example');
 insert into tw_identity.group_grants values('${o}','${g}','${a}','Owner'),('${o}','${g}','${worker}','Processor');
 insert into tw_identity.intake_rule_versions(org_id,group_id,version,interactive_definition) values('${o}','${g}',1,'{"forms":[]}');
 insert into tw_identity.form_design_v1 values('${o}','${g}',2,'{"forms":[{"title":"New","items":[]}]}');
 insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,receipt_id,submitted_at) values
 ('${s}','${o}','${g}','${guest}',1,'submitted',gen_random_uuid(),now()),('${draft}','${o}','${g}','${guest}',1,'draft',null,null);
 insert into tw_identity.organization_database_quota_v1 values('${o}',0,true,'files');
 insert into tw_identity.attachment_destinations values('${o}','${g}','${d}','talaworks_managed',true,now(),1000000);
 insert into tw_identity.storage_attempt_budget_v2 values(true,5000000);
 insert into tw_identity.storage_destination_budget_v2 values('${d}',1000000);
 insert into tw_attachment_http_private.owner_files_v1 values('${o}','active',1000000);
 `+section('create table tw_identity.group_pool','create function pg_temp.tw_patch')+
 section('create function tw_identity.pool_remaining','select pg_temp.tw_patch')+
 section('create function tw_identity.live_version','do $edit$')+file.slice(file.indexOf('create function tw_identity.unfinished_group')));
 await actor(guest);await assert.rejects(call());
 await actor(worker);assert.equal((await call()).published,undefined);
 await assert.rejects(call({action:'storage',confirm:true,mode:'shared'}));
 await actor(a);const initial=await call();
 assert.equal(initial.cases.length,1);assert.equal(initial.pending,true);
 const assign={action:'assign',submissionId:s,handler:worker,sequence:0,confirm:true};
 await call(assign);await assert.rejects(call(assign));
 assert.equal((await call()).cases[0].takeover,false);
 await db.exec("insert into tw_identity.group_takeover_v1 values('"+o+"','"+g+"',5);update tw_identity.group_assignments_v1 set assigned_at=now()-interval '6 minutes'");
 assert.equal((await call()).cases[0].takeover,true);
 assert.equal((await call()).cases[0].handler,worker);
 await db.exec("insert into tw_identity.case_messages_v1 values('"+s+"','"+worker+"',now())");
 assert.equal((await call()).cases[0].takeover,false);
 const publish={action:'publish',confirm:true,version:1,design:2,repeat:'after_closure',instructions:'',policy:{mode:'always'},ids:[],audience:'open_authenticated'};
 await assert.rejects(call({...publish,repeat:'no_repeat'}));
 await call(publish);await assert.rejects(call(publish));
 const updated=await call({groupRevision:4});
 assert.equal(updated.version,2);assert.equal(updated.pending,true);
 assert.equal((await call({groupRevision:4,version:1})).published.number,1);
 await call({groupRevision:4,action:'storage',mode:'shared',confirm:true});
 const grow=amount=>db.query("select tw_identity.admit_pool_v1($1,$2)",[d,amount]);
 await assert.rejects(grow(4000001));await grow(2000000);
 await db.exec("insert into tw_identity.attachment_reservations(destination_id,expected_bytes) values('"+d+"',2000000)");
 assert.equal((await call({groupRevision:5})).storage.used,'2000000');
 await assert.rejects(call({groupRevision:5,action:'storage',mode:'fixed',amount:'1',confirm:true}));
 await db.exec('update tw_identity.attachment_reservations set released_at=now()');
 assert.equal((await call({groupRevision:5})).storage.assigned,'1');
 }finally{await db.close();}
});
