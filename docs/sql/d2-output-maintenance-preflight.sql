-- Read-only companion to the hosted policy preflight. No case data,
-- session identifiers or query text. Locks can change after this statement.
with expected(signature,digest,definer) as (values
 ('tw_identity.require_data_intake()','637aa0c79364b5d2c4ad7739bb066e57',true),
 ('tw_identity.require_data_processing()','31d8c6ba08ff467f7f3d14e2269302da',true),
 ('tw_identity.data_case_public_history(uuid)','838189ca7e4cde3ba96f82dba709b0a7',false),
 ('tw_identity.data_case_state(uuid)','b8502dfdda4228ee849d62ad90676b50',false),
 ('tw_identity.data_my_history(uuid)','ff89deb9e326cc7cfb9cbd1ed70ce37f',true),
 ('tw_identity.data_staff_detail(uuid,uuid,uuid)','b4b9aefd14dfc7479c07e8b8f39d9be9',true),
 ('tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text)','968ae73c9d6a6269734d911b59c5c111',true)
), targets(relation,required) as (values
 ('tw_identity.data_intake_gate'::regclass,'exclusive'),
 ('tw_identity.organization_database_quota_v1','exclusive'),
 ('tw_identity.approval_output_reservations','access exclusive'),
 ('tw_identity.storage_attempts_v2','access exclusive'),
 ('tw_identity.storage_removal_jobs_v3','access exclusive'),
 ('tw_identity.storage_dispatch_v2','share row exclusive'),
 ('tw_identity.storage_recovery_jobs_v2','share row exclusive'),
 ('tw_identity.principals','share row exclusive'),
 ('tw_attachment_http_private.user_storage_proof_key','share row exclusive')
), conflicts as (
 select t.relation,l.granted from targets t join pg_locks l on l.relation=t.relation
 where l.locktype='relation' and l.pid is distinct from pg_backend_pid()
  and l.database=(select oid from pg_database where datname=current_database())
  and (t.required='access exclusive' or (t.required='exclusive' and l.mode<>'AccessShareLock')
    or (t.required='share row exclusive' and l.mode not in ('AccessShareLock','RowShareLock')))
)
select array(select e.signature from expected e left join pg_proc p on p.oid=to_regprocedure(e.signature)
 where p.oid is null or p.proowner<>'postgres'::regrole or md5(p.prosrc)<>e.digest
  or p.prosecdef<>e.definer or ('search_path=""'=any(p.proconfig)) is not true
 order by e.signature) as workflow_drift,
 (select count(*)=24 and bool_and(atttypid='boolean'::regtype and attnotnull)
   from pg_attribute where attrelid='tw_identity.data_intake_gate'::regclass and attnum>0 and not attisdropped)
  and not exists(select from pg_trigger where tgrelid='tw_identity.data_intake_gate'::regclass and not tgisinternal)
  as gate_shape,
 (select count(*)=9 and bool_and(c.relowner='postgres'::regrole and c.relkind='r')
   from targets t join pg_class c on c.oid=t.relation) as lock_targets,
 (select count(*)::int from conflicts where granted) as conflicting_locks,
 (select count(*)::int from conflicts where not granted) as queued_locks;
