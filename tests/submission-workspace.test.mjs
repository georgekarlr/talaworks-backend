import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';

const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
test('queue filters, role and stage boundaries, claims, handoffs, expired claims and history',async()=>{
 const db=new PGlite();
 const [o,g,owner,mgr,p1,p2,viewer,citizen,s,form,stage,item]=Array.from({length:12},()=>id());
 const dashboard=read('docs/sql/group-dashboard.sql'),limits=read('docs/sql/stage-permissions.sql');
 const queue=read('docs/sql/submission-workspace.sql');
 const section=(src,start,end)=>src.slice(src.indexOf(start),src.indexOf(end,src.indexOf(start)));
 const actor=a=>db.exec("set test.actor='"+a+"'");
 const run=async(input={})=>(await db.query('select tw_identity.group_dashboard_v1($1) as r',[JSON.stringify({
  action:'queue',organizationId:o,groupId:g,groupRevision:2,...input})])).rows[0].r;
 const task=()=>run({submissionId:s});
 const assign=(handler,sequence,reason,caseRevision=1)=>run({action:'assign',caseRevision,confirm:true,submissionId:s,handler,sequence,reason});
 const deny=p=>assert.rejects(p,e=>['42501','40001','22023'].includes(e.code));
 try{
 await db.exec(read('tests/fixtures/connected-outcomes.sql')+`
 create schema tw_attachment_http_private;create schema auth;create table auth.users(id uuid,email text);
 alter table tw_identity.data_submissions add interactive_state jsonb;
 alter table tw_identity.intake_rule_versions add interactive_definition jsonb;
 alter table tw_identity.audit add created_at timestamptz default clock_timestamp(),add subject_principal_id uuid,add group_revision int;
 create table tw_identity.case_messages_v1(submission_id uuid,author_id uuid,sent_at timestamptz);
 create function tw_identity.group_directory_summary(uuid,uuid,uuid) returns jsonb language sql as $$
  select jsonb_build_object('myRole',tw_identity.data_staff_role($1,$2,$3),'revision',revision,'status',status) from tw_identity.groups where id=$2$$;
 create function tw_identity.data_case_state(uuid) returns jsonb language sql as $$select '{"state":"received"}'::jsonb$$;
 create function tw_identity.database_quota_scope_v1() returns void language plpgsql as $$begin perform 'stage_limits_v1','group_takeover_v1';end$$;
 create function tw_identity.account_database_quota_v1() returns trigger language plpgsql as $$begin perform 'stage_limits_v1','group_takeover_v1';return null;end$$;
 create function tw_identity.deny_unmetered_database_truncate_v1() returns trigger language plpgsql as $$begin return null;end$$;
 begin;
 ${section(dashboard,'create table tw_identity.live_revisions','create function pg_temp.tw_patch')}
 ${section(dashboard,'create function tw_identity.takeover_ready','create function public.tw_group_dashboard')}
 ${section(limits,'create table tw_identity.stage_limits','-- Traverse only')}
 ${section(limits,'create function pg_temp.restrict_stage','select pg_temp.restrict_stage(')}
 ${limits.slice(limits.indexOf("select pg_temp.restrict_stage('group_dashboard_v1'"))}
 ${queue}
 commit;
 insert into tw_identity.organizations values('${o}','active');
 insert into tw_identity.groups values('${o}','${g}','active','${owner}','Example');
 insert into tw_identity.group_grants values('${o}','${g}','${owner}','Owner'),('${o}','${g}','${mgr}','Manager'),
 ('${o}','${g}','${p1}','Processor'),('${o}','${g}','${p2}','Approver'),('${o}','${g}','${viewer}','Viewer'),('${o}','${g}','${citizen}','Processor');
 insert into auth.users select principal_id,left(principal_id::text,6)||'@example.test' from tw_identity.group_grants;
 insert into tw_identity.intake_rule_versions(org_id,group_id,version,interactive_definition) values
 ('${o}','${g}',1,'{"forms":[{"stage":"${id()}","id":"${id()}","title":"Earlier","items":[]},{"stage":"${stage}","id":"${form}","title":"Renewal","items":[{"kind":"short_text","id":"${item}","label":"Name"}]}]}');
 insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,receipt_id,submitted_at,interactive_state)
 select case when i=1 then '${s}'::uuid else gen_random_uuid() end,'${o}','${g}','${citizen}',1,'submitted',gen_random_uuid(),
  now()+make_interval(secs=>i),jsonb_build_object('path',jsonb_build_array('${form}'),'answers',jsonb_build_object('${item}','Company '||i))
 from generate_series(1,25) i;
 insert into tw_identity.group_takeover_v1 values('${o}','${g}',5);
 `);
 await actor(id());await deny(run());
 await actor(owner);assert.equal((await run({search:'Company'})).matched,0);
 const config={action:'queue_title',groupRevision:1,confirm:true,version:1,field:item};
 await actor(mgr);await deny(run(config));await actor(owner);await run(config);
 assert.equal((await run()).cases.length,20);assert.equal((await run({page:1})).cases.length,5);
 assert.equal((await run({search:'company 1',stage:2})).matched,11);
 assert.equal((await run({order:'oldest'})).cases[0].id,s);
 assert.equal((await task()).cases[0].stage,2);
 await actor(viewer);assert.equal((await task()).candidates.length,0);await deny(assign(viewer,0));
 await actor(citizen);await deny(assign(citizen,0));
 await actor(p1);await deny(assign(p2,0));await deny(assign(p1,0,null,5));
 await assign(p1,0);assert.equal((await run({bucket:'mine'})).matched,1);
 await actor(p2);await deny(assign(p2,0));await deny(assign(p2,1,'Too early'));
 await actor(p1);await deny(assign(p2,1));await assign(p2,1,'Specialist review');
 await actor(mgr);assert.equal((await task()).history[0].reason,'Specialist review');
 assert.equal((await run()).loads[0].count,1);await assign(p1,2,'Staff absence');
 await db.exec("update tw_identity.group_assignments_v1 set assigned_at=now()-interval '6 minutes'");
 await actor(p2);assert.equal((await run({bucket:'takeover'})).matched,1);
 await db.exec(`insert into tw_identity.case_messages_v1 values('${s}','${p1}',clock_timestamp())`);
 await deny(assign(p2,3,'Resumed'));await db.exec("delete from tw_identity.case_messages_v1");
 await assign(p2,3,'Cover');await actor(mgr);await deny(assign(p1,3,'Stale'));
 await db.exec(`insert into tw_identity.stage_limits_v1 values('${o}','${g}','${p1}','${stage}','read')`);
 assert.ok(!(await task()).candidates.some(x=>x.id===p1));await deny(assign(p1,4,'Denied'));
 await actor(p1);assert.equal((await task()).history.length,0);
 await db.exec("update tw_identity.stage_limits_v1 set permission='none'");
 assert.equal((await run({search:'company'})).counts.all,0);await deny(task());
 await actor(owner);await db.exec(`update tw_identity.data_submissions set interactive_state=interactive_state||'{"request":"update"}' where id='${s}'`);
 assert.equal((await run({bucket:'waiting'})).matched,1);
 }finally{await db.close()}
});

test('worker validates queue scope, confirmation and response fields',async()=>{
 const {intakePolicy}=await import('../src/workers/intake-policy.ts');
 const origin='https://app.example.test',organizationId=id(),groupId=id(),submissionId=id();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://test.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',
  TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',
  TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true',
  TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 const req=(input={},rows=[{id:submissionId}])=>intakePolicy(new Request('https://talaworks-api.ceintelly.com/api/v1/group-dashboard',
  {method:'POST',body:JSON.stringify({action:'queue',organizationId,groupId,submissionId,...input}),
   headers:{origin,authorization:'Bearer '+id(),'x-talaworks-contract':'2026-11-30.v1','cf-connecting-ip':'192.0.2.1','content-type':'application/json'}}),
   env,async()=>Response.json({action:input.action||'queue',organizationId,groupId,page:0,revision:3,cases:rows,privateMarker:'hidden'}));
 assert.equal((await req({},[{id:id()}])).status,503);
 assert.equal((await req({action:'queue_title',groupRevision:2})).status,400);
 const response=await req();
 assert.equal(response.status,200);assert.equal((await response.json()).privateMarker,undefined);
});
