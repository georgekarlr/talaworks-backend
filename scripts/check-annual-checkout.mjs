import {readFileSync} from 'node:fs';
const sql=readFileSync(new URL('../docs/sql/annual-checkout.sql',import.meta.url),'utf8');
const renewals=readFileSync(new URL('../docs/sql/annual-renewals.sql',import.meta.url),'utf8');
const renewalCases=readFileSync(new URL('../tests/annual-renewal-cases.sql',import.meta.url),'utf8');
const storage=readFileSync(new URL('../docs/sql/independent-storage.sql',import.meta.url),'utf8');
const capacity=readFileSync(new URL('../docs/sql/effective-database-capacity.sql',import.meta.url),'utf8');
const capacityCases=readFileSync(new URL('../tests/organization-capacity.sql',import.meta.url),'utf8');
const storageCases=readFileSync(new URL('../tests/independent-storage.sql',import.meta.url),'utf8');
const managed=readFileSync(new URL('../docs/sql/managed-file-capacity.sql',import.meta.url),'utf8');
const preflight=readFileSync(new URL('../docs/sql/managed-preflight.sql',import.meta.url),'utf8');
const activation=readFileSync(new URL('../docs/sql/managed-activation.sql',import.meta.url),'utf8');
const pendingPlan=readFileSync(new URL('../docs/sql/pending-annual-plan.sql',import.meta.url),'utf8');
const admission=readFileSync(new URL('../docs/sql/managed-admission.sql',import.meta.url),'utf8');
const managedCases=readFileSync(new URL('../tests/managed-file-capacity.sql',import.meta.url),'utf8');
const cases=readFileSync(new URL('../tests/annual-checkout-cases.sql',import.meta.url),'utf8');
const schema=`begin;
set local statement_timeout='10s';
set local timezone='UTC';
create temp table organizations(id uuid primary key,owner_id uuid,status text);
create temp table memberships(org_id uuid,principal_id uuid,status text,id uuid default gen_random_uuid(),joined_at timestamptz default now());
create temp table seat_preferences_v1(org_id uuid primary key,priority uuid[],revision integer);
create temp table organization_database_quota_v1(org_id uuid primary key,additional_gb integer,
 used_bytes bigint default 0,reserved_bytes bigint default 0,limit_bytes bigint generated always as ((1::bigint+additional_gb)*1000000000) stored,
 enforcement_enabled boolean default false,policy_mode text default 'data_only');
create function pg_temp.simulated_time() returns timestamptz language sql stable as $t$
 select coalesce(nullif(current_setting('test.at',true),'')::timestamptz,statement_timestamp())
$t$;
create function pg_temp.database_quota_scope_v1(text,jsonb) returns uuid language sql as $t$ select ($2->>'org_id')::uuid $t$;
create function pg_temp.database_quota_row_bytes_v1(jsonb) returns bigint language sql as $t$ select ($1->>'bytes')::bigint $t$;
create function pg_temp.data_only_quota_essential_v2(text,text,jsonb,jsonb,boolean,bigint) returns boolean language sql as $t$ select false $t$;
create temp table groups(id uuid default gen_random_uuid(),org_id uuid,bytes bigint);
create temp table attachment_destinations(id uuid primary key,org_id uuid,mode text,quota_bytes bigint);
create temp table data_submissions(id uuid,org_id uuid,status text);
create temp table data_case_workflow(submission_id uuid,state text);
create temp table database_case_completion_v1(submission_id uuid,org_id uuid);
create temp table group_attachment_plans(org_id uuid,mode text);
create temp table attachment_rule_versions(org_id uuid);
create temp table approval_output_rule_versions(org_id uuid,policy text);
create temp table approval_output_drafts(submission_id uuid);
create temp table storage_destination_budget_v2(destination_id uuid primary key,max_held_attempts int,max_held_bytes bigint);
create temp table managed_destination_bindings(destination_id uuid primary key,provider text,fingerprint text);
create temp table byos_destination_bindings(destination_id uuid);
create temp table attachment_reservations(org_id uuid,destination_id uuid,expected_bytes bigint,released_at timestamptz);
create temp table approval_output_reservations(destination_id uuid,expected_bytes bigint,released_at timestamptz);
alter table pg_temp.memberships add column can_create_groups boolean default false;
alter table pg_temp.groups add column status text default 'active',add column name text default 'Example',add column owner_id uuid;
create temp table group_grants(org_id uuid,group_id uuid,principal_id uuid,preset text,primary key(group_id,principal_id));
alter table pg_temp.attachment_destinations add column group_id uuid,add column label text,add column enabled boolean default false,add column verified_at timestamptz;
create temp table storage_attempt_budget_v2(singleton boolean primary key,max_held_attempts integer,max_held_bytes bigint);
create temp table data_intake_gate(enabled boolean,processing_enabled boolean,attachment_planning_enabled boolean,attachment_transfers_enabled boolean,singleton boolean default true,byos_enabled boolean default false);
create temp table storage_retained_capacity_v2(enabled boolean);
create temp table registry(enabled boolean);
create function pg_temp.org_projection(uuid,uuid) returns jsonb language sql as $t$
 select jsonb_build_object('ownerPrincipalId',o.owner_id,'status',o.status) from pg_temp.organizations o
 join pg_temp.memberships m on m.org_id=o.id and m.principal_id=$2 and m.status='active' where o.id=$1
$t$;
create temp table storage_attempts_v2(submission_id uuid,destination_id uuid);
create temp table annual_php_prices_v1(version integer primary key,base_minor bigint,seat_minor bigint,database_minor bigint,file_minor bigint);
create temp table annual_reviews_v1(org_id uuid,owner_id uuid,revision integer,staff integer,extra_db integer,extra_tb integer,price_version integer);
create function pg_temp.actor() returns uuid language sql stable as $$select current_setting('test.actor')::uuid$$;
`+['organization_invoices','organization_checkout_binding','organization_payment_receipts','organization_entitlement'].map(n=>'create temp table '+n+' (like tw_billing_private.'+n+' including all);').join('\n');
const deps=`DO $deps$
DECLARE d text;
BEGIN
 FOR d IN SELECT pg_get_functiondef(p.oid) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE (n.nspname='tw_billing_private' AND p.proname IN ('deny_invoice_history_change','bind_approved_checkout','roster_v1','access_v1'))
    OR (n.nspname='tw_identity' AND p.proname IN ('require_paid_file_allocation_v3','destination_charged_bytes','enable_paid_file_quota_v3',
     'runtime_destination_registered','file_quota_completion_v3','guard_byos_destination'))
 ORDER BY CASE p.proname WHEN 'access_v1' THEN 1 ELSE 0 END
 LOOP
  EXECUTE replace(replace(d,'tw_billing_private.','pg_temp.'),'tw_identity.','pg_temp.');
 END LOOP;
END $deps$;`;
const src=(sql.split('CREATE FUNCTION public.tw_c2_')[0]+'\n'+renewals+'\n'+storage+'\n'+capacity+'\n'+managed+'\n'+preflight+'\n'+activation+'\n'+admission+'\n'+pendingPlan).replaceAll('tw_attachment_http_private.','pg_temp.').replaceAll('tw_billing_private.','pg_temp.').replaceAll('tw_identity.','pg_temp.').replaceAll('CREATE TABLE pg_temp.','CREATE TEMP TABLE pg_temp.').replaceAll("TG_TABLE_SCHEMA<>'tw_identity'","TG_TABLE_SCHEMA NOT LIKE 'pg_temp_%'").replaceAll('clock_timestamp()','pg_temp.simulated_time()').replaceAll('statement_timestamp()','pg_temp.simulated_time()').replace(/^REVOKE ALL[^;]+;/gm,'');
if(/tw_billing_private|tw_identity|tw_attachment_http_private|public[.]/.test(src+cases+renewalCases+storageCases+capacityCases+managedCases))throw Error('Unexpected test schema');
const at=src.indexOf('CREATE OR REPLACE FUNCTION pg_temp.subscription_summary_v1');
if(at<0)throw Error('Summary not found');
console.log([schema,src.slice(0,at),deps,src.slice(at),cases.replace(/rollback;\s*$/i,''),renewalCases.replace(/rollback;\s*$/i,''),storageCases.replace(/rollback;\s*$/i,''),capacityCases.replace(/rollback;\s*$/i,''),managedCases].join('\n'));
