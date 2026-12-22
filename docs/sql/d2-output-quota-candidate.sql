-- Disposable review only, after output inspection and a reviewed file policy.
-- Empty by default. Only the disposable upgrade rehearsal selects a populated
-- baseline in its transaction. No operational grants or provider changes.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
set local search_path=pg_catalog;
lock table tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1,
 tw_identity.approval_output_reservations,tw_identity.storage_removal_jobs_v3,
 tw_identity.storage_attempts_v2,tw_identity.output_unused_claims_v4,
 tw_identity.output_inspection_requests_v4 in share row exclusive mode;

-- Preserve the installed functions' identities, ACLs and settings. Only the
-- reviewed scope and either exact version of the quota meter can be extended.
do $review$
declare
 scope_fn regprocedure:='tw_identity.database_quota_scope_v1(text,jsonb)'::regprocedure;
 meter_fn regprocedure:='tw_identity.account_database_quota_v1()'::regprocedure;
 completion_fn regprocedure:='tw_identity.file_quota_completion_v3(text,text,jsonb,jsonb,uuid,bigint)'::regprocedure;
 baseline text:=nullif(current_setting('tw.output_quota_baseline',true),'');
 meter_digest text:=(select md5(prosrc) from pg_proc where oid=meter_fn);
 body text;
begin
 if current_user<>'postgres' or session_user<>'postgres'
 or not exists(select from tw_identity.data_intake_gate where singleton and not staff_output_transfers_enabled
  and not staff_output_cleanup_worker_enabled)
 or (baseline is null and (
    exists(select from tw_identity.organization_database_quota_v1 where enforcement_enabled)
    or exists(select from tw_identity.output_unused_claims_v4)
    or exists(select from tw_identity.output_inspection_requests_v4)
    or exists(select from tw_identity.approval_output_reservations)
    or exists(select from tw_identity.storage_removal_jobs_v3)))
 or tw_identity.output_history_guarded_v4() is distinct from true
 then raise exception 'Inactive output quota review required';end if;
 if baseline is not null and (
    baseline not in ('before_replacement','before_quota')
    or exists(select from tw_identity.data_intake_gate g, lateral jsonb_each(to_jsonb(g)) flag
      where flag.key~'enabled$' and flag.value is distinct from 'false'::jsonb)
    or (baseline='before_replacement' and (
     exists(select from tw_identity.approval_output_reservations where replaces_id is not null or replaces_revision is not null)
     or exists(select from tw_identity.storage_removal_jobs_v3 where output_reservation_id is not null
       or output_acknowledged_at is not null or output_renewals is not null)
     or exists(select from tw_identity.output_unused_claims_v4)
     or exists(select from tw_identity.output_inspection_requests_v4)))
 ) then raise exception 'Invalid populated output quota baseline or open gate';end if;
 -- The independent storage migration changed how current capacity is
 -- calculated. Do not accept a mix of the older and newer billing functions.
 if meter_digest='1532c1ff52ede9d58eb3e2f2dc3b5d6d' then
  if (select count(*) from tw_identity.data_intake_gate)<>1
   or (select md5(string_agg(f.key,',' order by f.key collate "C"))
       from tw_identity.data_intake_gate g,lateral jsonb_each(to_jsonb(g)) f
       where f.key~'enabled$') is distinct from 'f7187a72a7b7cf77a63df1865a219a1f'
   or exists(select from tw_identity.data_intake_gate g,lateral jsonb_each(to_jsonb(g)) f
       where f.key~'enabled$' and f.value is distinct from 'false'::jsonb)
  then raise exception 'Closed hosted workflow gates required';end if;
  if (select md5(string_agg(c.relname::text,',' order by c.relname::text collate "C"))
    from pg_trigger t join pg_class c on c.oid=t.tgrelid where c.relnamespace='tw_identity'::regnamespace
     and t.tgfoid=meter_fn and t.tgname='zz_database_quota_v1' and t.tgtype=29 and t.tgenabled='O' and t.tgqual is null)
     is distinct from '9c7d7923890fec17368e6793a5f3b25e'
   or exists(select from pg_roles r cross join pg_proc p where p.oid in (meter_fn,scope_fn,completion_fn)
      and r.rolname in ('anon','authenticated','authenticator','service_role','tw_attachment_service','tw_attachment_cleanup')
      and has_function_privilege(r.oid,p.oid,'execute'))
   or (select count(*) from pg_proc p join (values
    ('tw_billing_private.annual_coverage_v2(uuid,timestamptz)','bac93bdc3cc756030bc040be7fdebf9c',false),
    ('tw_billing_private.storage_capacity_v1(uuid,timestamptz)','998179529004ea5de9bcebb76f39780d',false),
    ('tw_billing_private.paid_managed_bytes_v3(uuid,integer)','057603952aacc6e18fa832b11ff8a01f',false),
    ('tw_billing_private.paid_database_term_matches_v2(uuid,integer)','94426eea8dbaf7c1e513321c7ec02a25',false),
    ('tw_identity.require_paid_file_allocation_v3(uuid,integer,uuid)','cebd1f1eb8c11c132e9fe8b7ac0611d2',false),
    ('tw_identity.guard_managed_admission_v1()','515ada123d9c806ae988c1e1b1812ac0',true)
   ) b(fn,digest,definer) on p.oid=to_regprocedure(b.fn) and md5(p.prosrc)=b.digest and p.prosecdef=b.definer
    where p.proowner='postgres'::regrole and 'search_path=""'=any(p.proconfig)
     and not exists(select from pg_roles r
      where r.rolname in ('anon','authenticated','authenticator','service_role','tw_attachment_service','tw_attachment_cleanup')
       and has_function_privilege(r.oid,p.oid,'execute')))<>6
   or (select count(*) from pg_trigger where tgfoid='tw_identity.guard_managed_admission_v1()'::regprocedure
    and tgname='zzz_managed_admission_v1' and tgtype=5 and tgenabled='O' and tgqual is null
    and tgrelid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.approval_output_reservations'::regclass,
      'tw_identity.storage_attempts_v2'::regclass))<>3
  then raise exception 'Independent storage baseline mismatch';end if;
 elsif meter_digest<>'efd3b2cbb0163850d74ec45f6cb806ce' or to_regprocedure('tw_billing_private.storage_capacity_v1(uuid,timestamptz)') is not null
 then raise exception 'Output quota baseline mismatch';end if;
 if (select count(*) from pg_proc p join (values
  (scope_fn,'08d9c8946b7a0cda1dda66dd0734ac1a',false),
  (meter_fn,meter_digest,true),
  (completion_fn,'c250b74b8ec1524186ebdbc90b89650f',false)
 ) b(fn,digest,definer) on p.oid=b.fn and md5(p.prosrc)=b.digest and p.prosecdef=b.definer
 where p.proowner='postgres'::regrole)<>3
 or (select count(*) from pg_trigger where tgfoid=meter_fn and tgenabled='O'
   and tgname='zz_database_quota_v1' and tgtype=29 and tgqual is null
   and tgrelid in ('tw_identity.storage_attempts_v2'::regclass,'tw_identity.storage_dispatch_v2'::regclass,
    'tw_identity.storage_recovery_jobs_v2'::regclass,'tw_identity.storage_removal_jobs_v3'::regclass,
    'tw_identity.approval_output_reservations'::regclass,'tw_identity.audit'::regclass))<>6
 then raise exception 'Output quota baseline mismatch';end if;

 -- Both history tables derive organization scope from their reservation.
 body:=replace(pg_get_functiondef(scope_fn),$old$WHEN p_table='approval_output_reservations' THEN$old$,
 $new$WHEN p_table IN ('output_unused_claims_v4','output_inspection_requests_v4') THEN
  SELECT s.org_id INTO o FROM tw_identity.approval_output_reservations r
   JOIN tw_identity.approval_output_drafts d ON d.id=r.draft_id
   JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE r.id=(p_row->>'reservation_id')::uuid;
 WHEN p_table='approval_output_reservations' THEN$new$);
 execute body;

 -- A renewal can recur indefinitely, so each append requires headroom.
 -- One-time completion audits must still work after admission closes.
 -- Match the actor, case and current statement's domain event. Authorization
 -- remains with the private command. Parent transaction IDs miss savepoints.
 body:=replace(pg_get_functiondef(completion_fn),$old$IF p_table='storage_attempts_v2' AND p_op='UPDATE' THEN$old$,
 $new$IF p_table='storage_removal_jobs_v3' AND p_op='UPDATE'
   AND p_old->'output_renewals' IS DISTINCT FROM p_new->'output_renewals' THEN RETURN false;END IF;
 IF p_table='audit' AND p_op='INSERT' AND p_new->>'event' IN
  ('output_replacement_cancelled','output_removal_requested','output_cleanup_completed') THEN
  RETURN EXISTS(SELECT FROM tw_identity.approval_output_drafts d
   JOIN tw_identity.data_submissions s ON s.id=d.submission_id
   JOIN tw_identity.approval_output_reservations r ON r.draft_id=d.id
   LEFT JOIN tw_identity.storage_removal_jobs_v3 j ON j.output_reservation_id=r.id AND j.job_id=r.cleanup_key
   LEFT JOIN tw_identity.output_unused_claims_v4 c ON c.reservation_id=r.id AND c.attempt_id=r.attempt_id
   WHERE s.org_id=p_org AND s.id=(p_new->>'target_id')::uuid AND d.author_id=(p_new->>'actor_id')::uuid
    AND CASE p_new->>'event'
     WHEN 'output_replacement_cancelled' THEN c.cancelled_at=r.released_at AND c.cancelled_at>=statement_timestamp()
     WHEN 'output_removal_requested' THEN j.state='requested' AND j.requested_at>=statement_timestamp()
     WHEN 'output_cleanup_completed' THEN j.state='observed' AND j.observed_at>=statement_timestamp()
    END);
 END IF;
 IF p_table='storage_attempts_v2' AND p_op='UPDATE' THEN$new$);
 execute body;

 -- Extend both fixed relation lists, including the data-only restriction.
 body:=replace(pg_get_functiondef(meter_fn),$old$'storage_recovery_jobs_v2','storage_removal_jobs_v3')$old$,
  $new$'storage_recovery_jobs_v2','storage_removal_jobs_v3','output_unused_claims_v4','output_inspection_requests_v4')$new$);

 -- Retire the remaining completion reserve only during the same verified
 -- zero-dispatch transition used by both existing charge retention guards.
 body:=replace(body,$old$AND before_row->>'published_at' IS NULL AND after_row->>'published_at' IS NOT NULL THEN$old$,
 $new$AND before_row->>'published_at' IS NULL AND
    (after_row->>'published_at' IS NOT NULL OR
     (before_row->>'cleaned_at' IS NULL AND after_row->>'cleaned_at' IS NOT NULL
      AND after_row->>'phase'='reserved' AND after_row->>'output_reservation_id' IS NOT NULL
      AND tw_identity.output_unused_claim_v4(aid,(after_row->>'cleaned_at')::timestamptz))) THEN$new$);

 -- The cancellation receipt or the first inspection request can draw
 -- from the matching attempt. Further requests are ordinary growth.
 body:=replace(body,$old$ELSIF TG_TABLE_NAME='storage_recovery_jobs_v2' AND TG_OP IN ('INSERT','UPDATE') THEN$old$,
 $new$ELSIF TG_TABLE_NAME IN ('output_unused_claims_v4','output_inspection_requests_v4') AND TG_OP='INSERT' THEN
  SELECT a.attempt_id INTO STRICT aux_attempt FROM tw_identity.storage_attempts_v2 a
   JOIN tw_identity.data_submissions s ON s.id=a.submission_id AND s.org_id=org
   WHERE a.output_reservation_id=(after_row->>'reservation_id')::uuid
    AND a.published_at IS NULL AND a.cleaned_at IS NULL
    AND (a.attempt_id=(after_row->>'attempt_id')::uuid OR EXISTS(
     SELECT FROM tw_identity.storage_dispatch_v2 x WHERE x.attempt_id=a.attempt_id
      AND x.operation_id=(after_row->>'operation_id')::uuid AND x.state IN ('spent','unknown')));
  IF TG_TABLE_NAME='output_inspection_requests_v4' AND EXISTS(
    SELECT FROM tw_identity.output_inspection_requests_v4 h
     WHERE h.operation_id=(after_row->>'operation_id')::uuid AND h.id<>(after_row->>'id')::uuid)
  THEN aux_attempt:=NULL;END IF;
 ELSIF TG_TABLE_NAME='storage_recovery_jobs_v2' AND TG_OP IN ('INSERT','UPDATE') THEN$new$);
 body:=replace(body,$old$net_growth:=delta+allocated-consumed-released;$old$,
 $new$IF quota.policy_mode='files' AND TG_TABLE_NAME IN ('output_unused_claims_v4','output_inspection_requests_v4')
   AND TG_OP='INSERT' AND aux_attempt IS NOT NULL AND delta BETWEEN 1 AND 16384 AND consumed=delta
  THEN essential:=true;END IF;
  net_growth:=delta+allocated-consumed-released;$new$);
 execute body;
 if meter_digest='1532c1ff52ede9d58eb3e2f2dc3b5d6d' and
  (select count(*) from pg_proc p join (values
    (meter_fn,'c236035ef8b2cedfd327607e64c37d80'),
    (scope_fn,'436e5d8228ddec165a320486faea2b09'),
    (completion_fn,'c84ee741aec4b30b0a5b03dcc2ebeb4d')
   ) target(fn,digest) on p.oid=target.fn and md5(p.prosrc)=target.digest)<>3
 then raise exception 'Independent storage patch mismatch';end if;
end $review$;

create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.output_unused_claims_v4
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.output_inspection_requests_v4
 for each row execute function tw_identity.account_database_quota_v1();

-- The original meter serializes each whole row in UTC. Even a nullable column
-- changes that size. Reconstruct the exact old shape before accepting a delta.
set local timezone='UTC';
set local datestyle='ISO, YMD';
do $reconcile$
declare
 baseline text:=nullif(current_setting('tw.output_quota_baseline',true),'');
 inventory constant text[]:=array[
  'approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions',
  'attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts',
  'audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow',
  'data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups',
  'intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts',
  'multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2',
  'storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3',
  'output_inspection_requests_v4','output_unused_claims_v4'];
 relation text;
 omitted text[];
 growth record;
 capacity bigint;
 independent boolean:=(select md5(prosrc)='c236035ef8b2cedfd327607e64c37d80' from pg_proc
   where oid='tw_identity.account_database_quota_v1()'::regprocedure);
begin
 if baseline is null then return;end if;
 lock table tw_identity.database_attempt_completion_v1,tw_identity.database_case_completion_v1 in share row exclusive mode;
 foreach relation in array inventory loop
  execute format('lock table tw_identity.%I in share row exclusive mode',relation);
 end loop;
 if (select count(*) from pg_trigger where tgfoid='tw_identity.account_database_quota_v1()'::regprocedure)<>cardinality(inventory)
 or (select count(*) from pg_trigger t join pg_class r on r.oid=t.tgrelid
     where r.relnamespace='tw_identity'::regnamespace and r.relname=any(inventory)
      and t.tgfoid='tw_identity.account_database_quota_v1()'::regprocedure
      and t.tgname='zz_database_quota_v1' and t.tgtype=29 and t.tgenabled='O' and t.tgqual is null)<>cardinality(inventory)
 or tw_identity.output_history_guarded_v4() is distinct from true
 or (select count(*) from pg_trigger t join (values
    ('tw_identity.output_unused_claims_v4'::regclass,'unused_claim_immutable_v4',27),
    ('tw_identity.output_unused_claims_v4','unused_claim_no_truncate_v4',34),
    ('tw_identity.output_inspection_requests_v4','output_inspection_fixed_v4',27),
    ('tw_identity.output_inspection_requests_v4','output_inspection_history_v4',34)
   ) expected(rel,name,kind) on t.tgrelid=expected.rel and t.tgname=expected.name and t.tgtype=expected.kind
   where t.tgfoid='tw_identity.storage_deny_history_change_v2()'::regprocedure
     and t.tgenabled='O' and t.tgqual is null)<>4
 then raise exception 'Incomplete output accounting inventory';end if;

 create temporary table output_totals_v4(
  org_id uuid primary key, old_used bigint not null, new_used bigint not null,
  held bigint not null default 0, retired bigint not null default 0
 ) on commit drop;
 foreach relation in array inventory loop
  omitted:=case
   when baseline='before_replacement' and relation='approval_output_reservations'
    then array['replaces_id','replaces_revision']
   when baseline='before_replacement' and relation='storage_removal_jobs_v3'
    then array['output_reservation_id','output_acknowledged_at','output_renewals']
   else '{}'::text[] end;
  execute format($scan$
   insert into pg_temp.output_totals_v4 as totals(org_id,old_used,new_used)
   select scope,case when $2 then 0 else sum(octet_length(convert_to((j-$1)::text,'UTF8'))) end,
     sum(octet_length(convert_to(j::text,'UTF8')))
   from (select tw_identity.database_quota_scope_v1(%L,to_jsonb(r)) scope,to_jsonb(r) j
         from tw_identity.%I r) records
   where scope is not null group by scope
   on conflict(org_id) do update set old_used=totals.old_used+excluded.old_used,
     new_used=totals.new_used+excluded.new_used
  $scan$,relation,relation) using omitted,relation in ('output_inspection_requests_v4','output_unused_claims_v4');
 end loop;

 if exists(select from tw_identity.storage_attempts_v2 a
   join tw_identity.data_submissions s on s.id=a.submission_id
   left join tw_identity.database_attempt_completion_v1 h on h.attempt_id=a.attempt_id
   where h.org_id is distinct from s.org_id)
 or exists(select from tw_identity.database_case_completion_v1 h
   left join tw_identity.data_submissions s on s.id=h.submission_id where h.org_id is distinct from s.org_id)
 then raise exception 'Output completion scope mismatch';end if;
 update pg_temp.output_totals_v4 t set held=h.bytes from (
  select org_id,sum(remaining_bytes) bytes from (
    select org_id,remaining_bytes from tw_identity.database_attempt_completion_v1
    union all select org_id,remaining_bytes from tw_identity.database_case_completion_v1
  ) balances group by org_id
 ) h where h.org_id=t.org_id;
 if exists(select from pg_temp.output_totals_v4 t full join tw_identity.organization_database_quota_v1 q using(org_id)
  where q.used_bytes is distinct from t.old_used or q.reserved_bytes is distinct from t.held)
 then raise exception 'Unexplained output quota drift';end if;

 -- A history row must point to the same attempt through both foreign keys.
 if exists(select from tw_identity.output_inspection_requests_v4 i where not exists(
   select from tw_identity.storage_dispatch_v2 x
   join tw_identity.storage_attempts_v2 a on a.attempt_id=x.attempt_id
   join tw_identity.approval_output_reservations r on r.id=a.output_reservation_id and r.attempt_id=a.attempt_id
   join tw_identity.approval_output_drafts d on d.id=r.draft_id and d.id=a.output_draft_id
   where x.operation_id=i.operation_id and r.id=i.reservation_id and a.submission_id=d.submission_id
    and r.replaces_id is not null and r.replaces_revision=i.revision and a.draft_revision=i.revision
 )) then raise exception 'Unverified historical output inspection';end if;
 -- Validate the settled history, independent of the original user's session.
 -- A later draft revision is allowed. No amount of elapsed time proves non-use.
 if exists(select from tw_identity.storage_attempts_v2 a where a.phase='reserved' and a.cleaned_at is not null
   and not exists(select from tw_identity.output_unused_claims_v4 c where c.attempt_id=a.attempt_id))
 or exists(select from tw_identity.output_unused_claims_v4 c where not exists(
  select from tw_identity.storage_attempts_v2 a
  join tw_identity.approval_output_reservations r on r.id=a.output_reservation_id and r.attempt_id=a.attempt_id
  join tw_identity.approval_output_drafts d on d.id=r.draft_id and d.id=a.output_draft_id
  join tw_identity.approval_output_reservations orig on orig.id=r.replaces_id and orig.draft_id=d.id
   and orig.destination_id=r.destination_id and orig.slot_id=r.slot_id and orig.committed_at is not null
  where a.attempt_id=c.attempt_id and r.id=c.reservation_id and a.submission_id=d.submission_id
   and a.actor_id=d.author_id and a.case_revision=d.case_revision and r.claim_revision=a.draft_revision
   and (a.slot_id,a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
     =(r.slot_id,r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
   and r.replaces_revision=a.draft_revision and r.replaces_id is not null and d.revision>a.draft_revision
   and a.phase='reserved' and a.provider_session is null and a.generation is null and a.published_at is null
   and r.committed_at is null and r.cleanup_key is null and r.generation is null
   and a.cleaned_at=c.cancelled_at and a.recovery_frozen_at=c.cancelled_at and r.released_at=c.cancelled_at
   and not exists(select from tw_identity.storage_dispatch_v2 x where x.attempt_id=a.attempt_id)
   and not exists(select from tw_identity.multipart_upload_sessions m
    where m.output_reservation_id=r.id or m.object_id=r.object_id)
 )) then raise exception 'Unverified historical output cancellation';end if;

 update pg_temp.output_totals_v4 t set retired=h.bytes from (
  select org_id,sum(remaining_bytes) bytes from tw_identity.database_attempt_completion_v1
   join tw_identity.output_unused_claims_v4 using(attempt_id) group by org_id
 ) h where h.org_id=t.org_id;
 -- A stored limit excludes independent extensions. Match the reviewed
 -- meter for positive growth only. Never grant space for an expired term.
 for growth in select t.org_id,t.new_used+t.held-t.retired as required_bytes,q.limit_bytes,
   q.additional_gb,q.policy_mode from pg_temp.output_totals_v4 t
   join tw_identity.organization_database_quota_v1 q using(org_id)
   where q.enforcement_enabled and t.new_used-t.retired>t.old_used
 loop
  capacity:=growth.limit_bytes;
  if independent then
   select (1::bigint+a.extra_db)*1000000000 into capacity
    from tw_billing_private.storage_capacity_v1(growth.org_id,clock_timestamp()) a
    where a.base_db=growth.additional_gb;
   if growth.policy_mode='data_only' and
      tw_billing_private.paid_database_term_matches_v2(growth.org_id,growth.additional_gb) is distinct from true
   then capacity:=null;end if;
  end if;
  if capacity is null or growth.required_bytes>capacity
  then raise exception 'Output quota upgrade exceeds available capacity';end if;
 end loop;

 update tw_identity.database_attempt_completion_v1 h set remaining_bytes=0
 from tw_identity.output_unused_claims_v4 c where h.attempt_id=c.attempt_id and h.remaining_bytes>0;
 update tw_identity.organization_database_quota_v1 q set used_bytes=t.new_used,reserved_bytes=t.held-t.retired
 from pg_temp.output_totals_v4 t where q.org_id=t.org_id and (t.old_used<>t.new_used or t.retired<>0);
 if exists(select from pg_temp.output_totals_v4 t join tw_identity.organization_database_quota_v1 q using(org_id)
   where q.used_bytes<>t.new_used or q.reserved_bytes<>t.held-t.retired)
 then raise exception 'Output quota reconciliation failed';end if;
end $reconcile$;
commit;
