import {readFileSync} from 'node:fs';
const sql=readFileSync(new URL('../docs/sql/annual-checkout.sql',import.meta.url),'utf8');
const renewals=readFileSync(new URL('../docs/sql/annual-renewals.sql',import.meta.url),'utf8');
const renewalCases=readFileSync(new URL('../tests/annual-renewal-cases.sql',import.meta.url),'utf8');
const cases=readFileSync(new URL('../tests/annual-checkout-cases.sql',import.meta.url),'utf8');
const schema=`begin;
set local statement_timeout='10s';
set local timezone='UTC';
create temp table organizations(id uuid primary key,owner_id uuid,status text);
create temp table memberships(org_id uuid,principal_id uuid,status text,id uuid default gen_random_uuid(),joined_at timestamptz default now());
create temp table seat_preferences_v1(org_id uuid primary key,priority uuid[],revision integer);
create temp table organization_database_quota_v1(org_id uuid primary key,additional_gb integer);
create temp table annual_php_prices_v1(version integer primary key,base_minor bigint,seat_minor bigint,database_minor bigint,file_minor bigint);
create temp table annual_reviews_v1(org_id uuid,owner_id uuid,revision integer,staff integer,extra_db integer,extra_tb integer,price_version integer);
create function pg_temp.actor() returns uuid language sql stable as $$select current_setting('test.actor')::uuid$$;
`+['organization_invoices','organization_checkout_binding','organization_payment_receipts','organization_entitlement'].map(n=>'create temp table '+n+' (like tw_billing_private.'+n+' including all);').join('\n');
const deps=`DO $deps$
DECLARE d text;
BEGIN
 FOR d IN SELECT pg_get_functiondef(p.oid) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='tw_billing_private' AND p.proname IN ('bind_approved_checkout','roster_v1','access_v1')
 ORDER BY CASE p.proname WHEN 'access_v1' THEN 1 ELSE 0 END
 LOOP
  EXECUTE replace(replace(d,'tw_billing_private.','pg_temp.'),'tw_identity.','pg_temp.');
 END LOOP;
END $deps$;`;
const src=(sql.split('CREATE FUNCTION public.tw_c2_')[0]+'\n'+renewals).replaceAll('tw_billing_private.','pg_temp.').replaceAll('tw_identity.','pg_temp.').replaceAll('CREATE TABLE pg_temp.','CREATE TEMP TABLE pg_temp.').replace(/^REVOKE ALL[^;]+;/gm,'');
if(/tw_billing_private|tw_identity|public[.]/.test(src+cases+renewalCases))throw Error('Unexpected test schema');
const at=src.indexOf('CREATE OR REPLACE FUNCTION pg_temp.subscription_summary_v1');
if(at<0)throw Error('Summary not found');
console.log([schema,src.slice(0,at),deps,src.slice(at),cases.replace(/rollback;\s*$/i,''),renewalCases].join('\n'));
