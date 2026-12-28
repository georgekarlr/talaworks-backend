import {randomUUID as id} from 'node:crypto';
import {readFileSync} from 'node:fs';
const read=p=>readFileSync(new URL('../../'+p,import.meta.url),'utf8');

// Disposable identities and records. Use the production role, seat, session,
// stage and dashboard functions. No network or production billing writes.
export async function setupQueue(db){
 const [o,g,owner,mgr,p1,p2,viewer,citizen,s,form,stage,item]=Array.from({length:12},()=>id());
 const dashboard=read('docs/sql/group-dashboard.sql'),limits=read('docs/sql/stage-permissions.sql');
 const queue=read('docs/sql/submission-workspace.sql');
 const section=(src,start,end)=>{
  const i=src.indexOf(start),j=src.indexOf(end,i);
  if(i<0||j<=i)throw Error('Missing SQL fixture dependency: '+start);
  return src.slice(i,j);
 };
 const directory=read('docs/sql/c3-group-directory-candidate.sql');
 const processing=read('docs/sql/d1-data-processing-candidate.sql');
 const billing=read('docs/sql/annual-organization-access.sql');
 const actor=a=>db.exec("set test.actor='"+a+"'");
 const run=async(input={})=>(await db.query('select tw_identity.group_dashboard_v1($1) as r',[JSON.stringify({
  action:'queue',organizationId:o,groupId:g,groupRevision:2,...input})])).rows[0].r;
 await db.exec(read('tests/fixtures/connected-outcomes.sql')+`
 create schema tw_attachment_http_private;create schema auth;create table auth.users(id uuid,email text);
 alter table tw_identity.data_submissions add interactive_state jsonb;
 alter table tw_identity.intake_rule_versions add interactive_definition jsonb;
 alter table tw_identity.audit add created_at timestamptz default clock_timestamp(),add subject_principal_id uuid,add group_revision int;
 create table tw_identity.case_messages_v1(submission_id uuid,author_id uuid,sent_at timestamptz);
 alter table tw_identity.organizations add primary key(id),add owner_id uuid;
 create table tw_identity.memberships(org_id uuid,principal_id uuid,status text,joined_at timestamptz,id uuid default gen_random_uuid());
 create table tw_billing_private.organization_entitlement(org_id uuid,invoice_id uuid);
 create table tw_billing_private.organization_invoices(org_id uuid,invoice_id uuid,period_start timestamptz,period_end timestamptz,
  billable_members int,managed_storage_tb int,additional_database_gb int,merchant_reference text,interval_months int,
  payable_currency text,payable_minor bigint);
 create table tw_billing_private.organization_payment_receipts(invoice_id uuid,provider_checkout_id text,currency text,paid_minor bigint,merchant_reference text);
 create table tw_billing_private.organization_checkout_binding(invoice_id uuid,merchant_reference text,checkout_id text);
 drop function tw_billing_private.annual_term_v1(uuid),tw_identity.member_of(uuid,uuid),
  tw_identity.group_directory_lock(uuid,uuid),tw_identity.data_staff_role(uuid,uuid,uuid);
 ${section(billing,'CREATE TABLE tw_billing_private.seat_preferences_v1','CREATE FUNCTION tw_billing_private.subscription_summary_v1')}
 ${section(billing,'CREATE OR REPLACE FUNCTION tw_identity.member_of','CREATE OR REPLACE FUNCTION tw_identity.org_projection')}
 ${section(directory,'create function tw_identity.group_directory_lock','create function tw_identity.group_directory_list')}
 ${section(processing,'create function tw_identity.data_staff_role','create function tw_identity.data_case_public_history')}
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
 ${read('docs/sql/queue-session.sql')}
 commit;
 insert into tw_identity.organizations values('${o}','active','${owner}');
 insert into tw_billing_private.organization_entitlement values('${o}',gen_random_uuid());
 insert into tw_billing_private.organization_invoices select org_id,invoice_id,now()-interval '1 day',now()+interval '364 days',
  6,0,0,'fixture',12,'PHP',5000 from tw_billing_private.organization_entitlement;
 insert into tw_billing_private.organization_payment_receipts select invoice_id,'checkout','PHP',5000,'fixture' from tw_billing_private.organization_entitlement;
 insert into tw_billing_private.organization_checkout_binding select invoice_id,'fixture','checkout' from tw_billing_private.organization_entitlement;
 insert into tw_identity.groups values('${o}','${g}','active','${owner}','Example');
 insert into tw_identity.group_grants values('${o}','${g}','${owner}','Owner'),('${o}','${g}','${mgr}','Manager'),
 ('${o}','${g}','${p1}','Processor'),('${o}','${g}','${p2}','Approver'),('${o}','${g}','${viewer}','Viewer'),('${o}','${g}','${citizen}','Processor');
 insert into tw_identity.memberships(org_id,principal_id,status,joined_at)
  select org_id,principal_id,'active',now() from tw_identity.group_grants;
 insert into auth.users select principal_id,left(principal_id::text,6)||'@example.test' from tw_identity.group_grants;
 insert into tw_identity.intake_rule_versions(org_id,group_id,version,interactive_definition) values
 ('${o}','${g}',1,'{"forms":[{"stage":"${id()}","id":"${id()}","title":"Earlier","items":[]},{"stage":"${stage}","id":"${form}","title":"Renewal","items":[{"kind":"short_text","id":"${item}","label":"Name"}]}]}');
 insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,receipt_id,submitted_at,interactive_state)
 select case when i=1 then '${s}'::uuid else gen_random_uuid() end,'${o}','${g}','${citizen}',1,'submitted',gen_random_uuid(),
  now()+make_interval(secs=>i),jsonb_build_object('path',jsonb_build_array('${form}'),'answers',jsonb_build_object('${item}','Company '||i))
 from generate_series(1,25) i;
 insert into tw_identity.group_takeover_v1 values('${o}','${g}',5);
 `);
 return {o,g,owner,mgr,p1,p2,viewer,citizen,s,form,stage,item,actor,run};
}
