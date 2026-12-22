-- Read-only postflight. Safe to query on either side of a lost commit reply.
-- Compare with the hosted and maintenance preflights before classifying a result.
with callers as (
 select oid from pg_roles where rolname in ('anon','authenticated','authenticator','service_role','tw_attachment_service','tw_attachment_cleanup')
), selected as (
 select p.*,n.nspname from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where (n.nspname='public' and p.proname='tw_user_recovery_observe_v4')
  or (n.nspname='tw_identity' and p.proname in (
    'account_database_quota_v1','acknowledge_output_deletion_v4','active_output_owner_v4',
    'approve_output_cleanup_v4','approve_output_inspection_v4','authorized_output_job_v4',
    'cancel_unused_replacement_v4','check_multipart_replacement_v4','database_quota_scope_v1',
    'dispatch_output_cleanup_v4','file_quota_completion_v3','finish_output_recheck_v4',
    'freeze_output_target_v4','guard_output_inspection_v4','guard_output_replacement',
    'guard_storage_removal_job_v3','inspect_output_cleanup_v4','lock_output_cleanup_v4',
    'lock_output_job_v4','lock_output_original','output_cleanup_dispatch_v4',
    'output_cleanup_observed_v4','output_cleanup_owner_v4','output_cleanup_source_v4',
    'output_dispatch_complete_v4','output_history_guarded_v4','output_inspection_status_v4',
    'output_inspection_target_v4','output_unused_claim_v4','record_output_cleanup_v4',
    'removal_attempt_finalization_allowed_v3','renew_output_cleanup_v4','request_output_cleanup_v4',
    'request_output_inspection_v4','reserve_output_attachment','reserve_output_change',
    'reserve_output_replacement','review_output_renewal_v4','spend_output_cleanup_v4',
    'storage_retain_attempt_charge_v2'
  ))
), history as (
 select c.oid,c.relowner,c.relrowsecurity from pg_class c
 where c.relnamespace='tw_identity'::regnamespace and c.relkind='r'
  and c.relname in ('output_unused_claims_v4','output_inspection_requests_v4')
), meters as (
 select c.relname::text as name from pg_trigger t join pg_class c on c.oid=t.tgrelid
 where c.relnamespace='tw_identity'::regnamespace and t.tgfoid='tw_identity.account_database_quota_v1()'::regprocedure
  and t.tgname='zz_database_quota_v1' and t.tgtype=29 and t.tgenabled='O' and t.tgqual is null
), evidence as (
select (select count(*)::int from selected) as routines,
 (select md5(string_agg(jsonb_build_array(nspname,proname,oidvectortypes(proargtypes),prorettype::regtype::text,
   proretset,prosecdef,provolatile,proconfig,prosrc)::text,',' order by nspname collate "C",proname collate "C",
   oidvectortypes(proargtypes) collate "C")) from selected) as definition_digest,
 (select count(*)=6 from callers)
  and not exists(select from selected p where p.proowner<>'postgres'::regrole
   or exists(select from callers r where has_function_privilege(r.oid,p.oid,'execute'))) as private_routines,
 (select count(*)::int from history) as history_tables,
 not exists(select from history h where not h.relrowsecurity or h.relowner<>'postgres'::regrole
  or exists(select from callers r where has_table_privilege(r.oid,h.oid,'select,insert,update,delete,truncate,references,trigger')
   or has_any_column_privilege(r.oid,h.oid,'select,insert,update,references'))) as private_history,
 (select md5(string_agg(name,',' order by name collate "C")) from meters) as meter_digest,
 (select count(*)=1 and bool_and(g.singleton and g.enabled and g.processing_enabled and g.attachment_planning_enabled)
    from tw_identity.data_intake_gate g)
  and (select md5(string_agg(f.key,',' order by f.key collate "C"))='f7187a72a7b7cf77a63df1865a219a1f'
     and bool_and(f.value=to_jsonb(f.key in ('enabled','processing_enabled','attachment_planning_enabled')))
    from tw_identity.data_intake_gate g,lateral jsonb_each(to_jsonb(g)) f where f.key~'enabled$') as original_switches,
 not pg_is_in_recovery() and not exists(
  select from pg_locks l where l.locktype='relation' and l.relation='tw_identity.data_intake_gate'::regclass
   and l.database=(select oid from pg_database where datname=current_database())
   and l.pid is distinct from pg_backend_pid() and l.mode<>'AccessShareLock'
 ) as settled
)
select e.*,case
 when (private_routines and private_history and original_switches and settled) is not true then 'review'
 when routines=8 and definition_digest='a1fe76aef0b343e339c8ca0001c9cf65'
  and history_tables=0 and meter_digest='9c7d7923890fec17368e6793a5f3b25e' then 'original'
 when routines=41 and definition_digest='40a84009fa2203724b7173503616b676'
  and history_tables=2 and meter_digest='91b180add5cdf2f12be813cce9fb82ae' then 'upgraded'
 else 'review' end as observed_state
from evidence e;
