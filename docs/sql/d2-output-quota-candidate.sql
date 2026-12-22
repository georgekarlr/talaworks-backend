-- Disposable review only, after output inspection and the 13D20H file policy.
-- Requires an empty replacement history. No backfill or operational grants.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
set local search_path=pg_catalog;
lock table tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1,
 tw_identity.approval_output_reservations,tw_identity.storage_removal_jobs_v3,
 tw_identity.storage_attempts_v2,tw_identity.output_unused_claims_v4,
 tw_identity.output_inspection_requests_v4 in share row exclusive mode;

-- Preserve the installed functions' identities, ACLs and settings. Only the
-- reviewed 13D20F scope and 13D20H admission bodies can be extended here.
do $review$
declare
 scope_fn regprocedure:='tw_identity.database_quota_scope_v1(text,jsonb)'::regprocedure;
 meter_fn regprocedure:='tw_identity.account_database_quota_v1()'::regprocedure;
 completion_fn regprocedure:='tw_identity.file_quota_completion_v3(text,text,jsonb,jsonb,uuid,bigint)'::regprocedure;
 body text;
begin
 if current_user<>'postgres' or session_user<>'postgres'
 or not exists(select from tw_identity.data_intake_gate where singleton and not staff_output_transfers_enabled
  and not staff_output_cleanup_worker_enabled)
 or exists(select from tw_identity.organization_database_quota_v1 where enforcement_enabled)
 or exists(select from tw_identity.output_unused_claims_v4)
 or exists(select from tw_identity.output_inspection_requests_v4)
 or exists(select from tw_identity.approval_output_reservations)
 or exists(select from tw_identity.storage_removal_jobs_v3)
 or tw_identity.output_history_guarded_v4() is distinct from true
 then raise exception 'Inactive output quota review required';end if;
 if (select count(*) from pg_proc p join (values
  (scope_fn,'08d9c8946b7a0cda1dda66dd0734ac1a',false),
  (meter_fn,'efd3b2cbb0163850d74ec45f6cb806ce',true),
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
end $review$;

create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.output_unused_claims_v4
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.output_inspection_requests_v4
 for each row execute function tw_identity.account_database_quota_v1();
commit;
