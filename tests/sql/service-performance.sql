-- Rollback-only verification of scope isolation and policy predicates.
begin;
set local statement_timeout='10s';
with accounts as materialized (
 select distinct g.owner_id as actor,g.org_id as org from tw_identity.groups g where g.name='D3 Workflow Test'
 union
 select distinct s.applicant_id,s.org_id from tw_identity.data_submissions s join tw_identity.groups g on g.id=s.group_id and g.org_id=s.org_id where g.name='D3 Workflow Test'
), baseline as materialized (
 select u.actor,u.org as workspace,n.* from accounts u cross join lateral tw_identity.notice_feed_v1(u.actor) n
), scopes(scope_name) as (values ('staff'),('applicant'),('both'),('outside')),
expected as (
 select s.scope_name,b.* from baseline b cross join scopes s where s.scope_name='both' or
  (s.scope_name=b.audience and (b.audience='applicant' or b.org=b.workspace))
), actual as (
 select s.scope_name,u.actor,u.org as workspace,n.* from accounts u cross join scopes s
 cross join lateral tw_identity.scoped_notice_feed_v1(u.actor,
  case when s.scope_name='outside' then 'staff' when s.scope_name<>'both' then s.scope_name end,
  case s.scope_name when 'staff' then u.org when 'outside' then '00000000-0000-0000-0000-000000000000'::uuid end) n
), diff as (
 (select * from expected except all select * from actual)
 union all (select * from actual except all select * from expected)
)
select (select count(*) from accounts) as accounts,(select count(*) from expected) as checked,(select count(*) from diff) as differences;
select has_function_privilege('authenticated','public.tw_action_center_v1(jsonb)','execute') as rpc_ok,not has_function_privilege('anon','public.tw_action_center_v1(jsonb)','execute') as anon_denied,not has_function_privilege('authenticated','tw_identity.scoped_notice_feed_v1(uuid,text,uuid)','execute') as helper_private,(select count(*) from pg_policies where schemaname='tw_identity' and qual like '% SELECT current_setting(%') as optimized,(select count(*) from pg_policies where schemaname='tw_identity' and policyname in ('storage_v2_output_observation_lock','storage_v2_applicant_observation_lock') and with_check='false') as locks_preserved;
-- The synthetic subject/destination exists only in this rollback-only test.
do $fixtures$
declare
 p record; sample text; expected boolean; actual boolean;
 key text; col text;
begin
 for p in select * from pg_policies where schemaname='tw_identity' and policyname in ('http_owner_output_reservation_read','storage_v2_output_observation_lock','storage_v2_transfer_destination_read','http_owner_reservations_read','storage_v2_applicant_observation_lock','storage_v2_legacy_multipart_read','http_owner_bound_principal_read') loop
  key:=case when p.tablename='principals' then 'request.jwt.claim.sub' else 'tw.runtime_destinations' end;
  col:=case when p.tablename in ('principals','attachment_destinations') then 'id' else 'destination_id' end;
  foreach sample in array array['','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002'] loop
   perform set_config(key,case when p.tablename='principals' or sample='' then sample else jsonb_build_array(jsonb_build_object('destinationId',sample))::text end,true);
   expected:=sample='00000000-0000-0000-0000-000000000001';
   execute format('select (%s) is true from (values (''00000000-0000-0000-0000-000000000001''::uuid)) as %I(%I)',p.qual,p.tablename,col) into actual;
   if actual is distinct from expected then raise exception 'Policy fixture mismatch for %',p.policyname; end if;
  end loop;
 end loop;
end $fixtures$;
rollback;
