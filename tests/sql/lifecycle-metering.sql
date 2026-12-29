-- Run after lifecycle-metering.sql. No production identity, credential or persistent data is needed.
begin;
set local statement_timeout='10s';
create temp table fixture as select gen_random_uuid() org,gen_random_uuid() owner_id,gen_random_uuid() staff,gen_random_uuid() contact;
create temp table organizations as select org as id,owner_id,'active'::text status from fixture;
create temp table memberships as select org as org_id,owner_id as principal_id,'active'::text status from fixture;
create temp table organization_database_quota_v1 as select org org_id, false enforcement_enabled, 30::bigint used_bytes,5::bigint reserved_bytes from fixture;
create temp table attachment_destinations as select org org_id, 'talaworks_managed'::text mode, 42::bigint quota_bytes from fixture;
create temp table owner_files_v1 as select org org_id, 'stored'::text state, 11::bigint bytes from fixture;
create temp table contacts as select org,contact member,owner_id,array['alerts'] rights from fixture;
create temp table verifier as select sha256(convert_to(repeat('q',64),'UTF8')) fingerprint;
create temp table lifecycle_state(like tw_terms_v2.lifecycle_state including all);
create temp table incidents(like tw_terms_v2.incidents including all);
create temp table reminders(like tw_terms_v2.reminders including all);
create temp table keep_choices(like tw_terms_v2.keep_choices including all);
create function pg_temp.eligible(pg_temp.contacts) returns boolean language sql as $$select true$$;
create function pg_temp.roster_v1(uuid) returns table(principal uuid,position_no bigint) language sql as
 $$select staff,1::bigint from pg_temp.fixture where org=$1$$;
create function pg_temp.access_v1(uuid,uuid) returns text language sql as
 $$select 'active'::text from pg_temp.fixture where org=$1 and staff=$2$$;
create function pg_temp.annual_term_v1(uuid) returns table(ends_at timestamptz) language sql as $$select now()+interval '1 year'$$;
create function pg_temp.units(uuid,timestamptz) returns table(target text,sku text,through_at timestamptz) language sql as
 $$select v,v,now()+interval '1 year' from unnest(array['TW_ANNUAL','TW_STAFF']) v$$;
do $copy$
declare ddl text:=pg_get_functiondef('public.tw_lifecycle_v1(jsonb)'::regprocedure); n text;
begin
 ddl:=replace(ddl,'public.tw_lifecycle_v1','pg_temp.test_lifecycle');
 ddl:=replace(ddl,'SECURITY DEFINER','SECURITY INVOKER');
 ddl:=replace(ddl,'''tw_terms_v2'', ''pg_temp''','''pg_temp''');
 foreach n in array array['tw_collection','tw_identity','tw_team','tw_billing_private','tw_terms_v2','tw_attachment_http_private'] loop
  ddl:=replace(ddl,n||'.','pg_temp.');
 end loop;
 if ddl not like 'CREATE OR REPLACE FUNCTION pg_temp.%' or ddl like '%tw\_%' escape '\' then raise exception 'Review additional dependencies';end if;
 execute ddl;
end $copy$;

do $checks$
declare f fixture%rowtype; req jsonb; service jsonb; control jsonb; result jsonb; who uuid;
begin
 select * into strict f from fixture;
 control:='{"paused":false,"revision":1,"windows":"{}"}';
 service:=jsonb_build_object('scope',f.org,'asOf',clock_timestamp(),'automaticRemoval',false,'holds','{}'::jsonb,
  'controls',jsonb_build_object('base',control,'files',control,'db',control),
  'policy','{"app":"talaworks","revision":1,"scan":true,"preview":false,"lead_days":[]}'::jsonb);
 req:=jsonb_build_object('actor',f.owner_id,'op','read','scope',f.org,'service',service);
 perform set_config('request.headers','{}',true);
 begin perform pg_temp.test_lifecycle(req);raise exception 'Missing service proof';exception when insufficient_privilege then null;end;
 perform set_config('request.headers',jsonb_build_object('x-tw-collection',repeat('q',64))::text,true);
 begin perform pg_temp.test_lifecycle(req||jsonb_build_object('actor',gen_random_uuid()));raise exception 'Foreign actor';exception when insufficient_privilege then null;end;
 result:=pg_temp.test_lifecycle(req||jsonb_build_object('actor',f.staff));
 if result->>'role' is distinct from 'staff' or result ?| array['metering','resources','notices','terms'] then raise exception 'Staff projection';end if;
 foreach who in array array[f.owner_id,f.contact] loop
  result:=pg_temp.test_lifecycle(req||jsonb_build_object('actor',who));
  if result->>'role' is distinct from (case when who=f.owner_id then 'owner' else 'contact' end)
   or not (result @> '{"metering":"pending","staff":1,"seats":1,"allocated":42,"preview":false}'::jsonb)
   or result->'resources' is distinct from '[]'::jsonb or jsonb_array_length(result->'terms') is distinct from 2 then raise exception 'Pending projection';end if;
 end loop;
 if pg_temp.test_lifecycle(req||'{"op":"scan"}') is distinct from '{}'::jsonb then raise exception 'Scan';end if;
 begin perform pg_temp.test_lifecycle(req||'{"op":"keep"}');raise exception 'Keep unexpectedly allowed';exception when invalid_parameter_value then null;end;
 delete from organization_database_quota_v1;
 if pg_temp.test_lifecycle(req)->>'metering' is distinct from 'pending' then raise exception 'Missing quota';end if;
 if exists(table lifecycle_state) or exists(table reminders) or exists(table incidents) or exists(table keep_choices) then raise exception 'Unexpected write';end if;
 insert into organization_database_quota_v1 values(f.org,true,30,5);
 result:=pg_temp.test_lifecycle(req);
 if result ? 'metering' or not (result->'resources' @> '[{"resource":"db","used":35},{"resource":"files","used":53}]'::jsonb)
   or jsonb_array_length(result->'resources') is distinct from 3 or not exists(table lifecycle_state) then raise exception 'Enabled meter changed';end if;
 update organization_database_quota_v1 set enforcement_enabled=false;
 update lifecycle_state set seats=2;
 insert into incidents(subject,resource,started,original_due,due,excess,revision) values(f.org,'db',now(),now(),now(),3,1);
 perform pg_temp.test_lifecycle(req);
 if exists(table reminders) or exists(select from incidents where closed is not null)
  or (select seats from lifecycle_state) is distinct from 2 then raise exception 'Pending read changed lifecycle state';end if;
end $checks$;
select 'passed' as pending_and_enabled_metering;
rollback;
