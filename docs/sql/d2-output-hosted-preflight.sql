-- Read-only comparison for the independent storage baseline. Returns metadata
-- and blocker flags only. This is not a deployment or activation decision.
with expected(signature,digest,definer) as (values
 ('tw_identity.account_database_quota_v1()','1532c1ff52ede9d58eb3e2f2dc3b5d6d',true),
 ('tw_identity.database_quota_scope_v1(text,jsonb)','08d9c8946b7a0cda1dda66dd0734ac1a',false),
 ('tw_identity.file_quota_completion_v3(text,text,jsonb,jsonb,uuid,bigint)','c250b74b8ec1524186ebdbc90b89650f',false),
 ('tw_identity.guard_storage_removal_job_v3()','e3c377dad54bba875afe86cb315455e8',false),
 ('tw_identity.reserve_output_attachment(uuid,integer,uuid,uuid,bigint,text,text)','4cd9616aba5c60fe35051574410011fb',true),
 ('tw_identity.storage_deny_history_change_v2()','e7d9707b29cdebadaff7e9897db7c312',false),
 ('tw_identity.storage_guard_attempt_v2()','677a252894f047f1b063bea55a8f3a04',true),
 ('tw_identity.storage_guard_dispatch_v2()','37fef5c127e66e9e93e2e9d0d24e9773',false),
 ('tw_identity.storage_retain_attempt_charge_v2()','9a47b8ae200cf3b75bd11d5ac988bf6f',true),
 ('tw_identity.removal_attempt_finalization_allowed_v3(tw_identity.storage_attempts_v2,tw_identity.storage_attempts_v2)','19082b51e212464f46a0b6550fd04a6d',false),
 ('public.tw_user_recovery_observe_v4(text,text)','59d850895230814df90615b7c393aa2a',true),
 ('tw_billing_private.annual_coverage_v2(uuid,timestamptz)','bac93bdc3cc756030bc040be7fdebf9c',false),
 ('tw_billing_private.storage_capacity_v1(uuid,timestamptz)','998179529004ea5de9bcebb76f39780d',false),
 ('tw_billing_private.paid_managed_bytes_v3(uuid,integer)','057603952aacc6e18fa832b11ff8a01f',false),
 ('tw_billing_private.paid_database_term_matches_v2(uuid,integer)','94426eea8dbaf7c1e513321c7ec02a25',false),
 ('tw_identity.require_paid_file_allocation_v3(uuid,integer,uuid)','cebd1f1eb8c11c132e9fe8b7ac0611d2',false),
 ('tw_identity.guard_managed_admission_v1()','515ada123d9c806ae988c1e1b1812ac0',true)
), callers as (
 select oid from pg_roles where rolname in ('anon','authenticated','authenticator','service_role','tw_attachment_service','tw_attachment_cleanup')
), drift as (
 select e.signature from expected e left join pg_proc p on p.oid=to_regprocedure(e.signature)
 where p.oid is null or p.proowner<>'postgres'::regrole or md5(p.prosrc)<>e.digest or p.prosecdef<>e.definer
  or ('search_path=""'=any(p.proconfig)) is not true
  or exists(select from callers c where has_function_privilege(c.oid,p.oid,'execute'))
), gates as (
 select f.key,f.value from tw_identity.data_intake_gate g,lateral jsonb_each(to_jsonb(g)) f
 where f.key~'enabled$' and g.singleton
), meters as (
 select c.relname::text as name from pg_trigger t join pg_class c on c.oid=t.tgrelid
 where c.relnamespace='tw_identity'::regnamespace and t.tgfoid='tw_identity.account_database_quota_v1()'::regprocedure
  and t.tgname='zz_database_quota_v1' and t.tgtype=29 and t.tgenabled='O' and t.tgqual is null
)
select current_setting('is_superuser')='off' and current_user='postgres' and session_user='postgres' as restricted_owner,
 (select count(*)=6 from callers) as roles_present,
 array(select signature from drift order by signature) as function_drift,
 (select count(*)=1 from tw_identity.data_intake_gate) and
 (select md5(string_agg(key,',' order by key collate "C")) is not distinct from 'f7187a72a7b7cf77a63df1865a219a1f' from gates) as gate_inventory,
 array(select key from gates where value is distinct from 'false'::jsonb order by key) as open_gates,
 (select md5(string_agg(name,',' order by name collate "C")) is not distinct from '9c7d7923890fec17368e6793a5f3b25e' from meters) as meter_inventory,
 (select count(*)=3 from pg_trigger where tgfoid='tw_identity.guard_managed_admission_v1()'::regprocedure
  and tgname='zzz_managed_admission_v1' and tgtype=5 and tgenabled='O' and tgqual is null
  and tgrelid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.approval_output_reservations'::regclass,
  'tw_identity.storage_attempts_v2'::regclass)) as managed_guards,
 (select count(*)=2 from pg_constraint where convalidated and
  ((conrelid='tw_identity.storage_attempts_v2'::regclass and conname='storage_cleaned_v2')
  or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='output_cleanup_state'))) as constraints_present,
 exists(select from tw_attachment_http_private.user_storage_proof_key) as inspection_key_present,
 exists(select from tw_identity.storage_recovery_jobs_v2) as recovery_history,
 exists(select from tw_identity.storage_removal_jobs_v3 where state in ('requested','approved','spent')) as unfinished_removal,
 exists(select from tw_identity.organization_database_quota_v1 where enforcement_enabled)
  or exists(select from tw_identity.approval_output_reservations)
  or exists(select from tw_identity.storage_removal_jobs_v3) as populated_review_required,
 to_regclass('tw_identity.output_unused_claims_v4') is not null
  or to_regclass('tw_identity.output_inspection_requests_v4') is not null
  or exists(select from pg_attribute where attrelid='tw_identity.approval_output_reservations'::regclass
    and attname in ('replaces_id','replaces_revision') and not attisdropped) as prior_install;
