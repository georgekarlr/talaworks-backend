-- 13D20D: auxiliary completion accounting and cancellation without provider deletion.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.attachment_reservations,tw_identity.approval_output_reservations,tw_identity.storage_attempts_v2 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Inactive storage and quota required';END IF;
END $guard$;
-- Private predicate called by existing owner/actor-scoped domain functions.
-- Scope and object identity are both checked; no deletion or absence claim.
CREATE FUNCTION tw_identity.unclaimed_file_reservation_v3(p_kind text,p_res uuid,p_object uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $claim$
 SELECT coalesce(p_kind IN ('applicant','output') AND p_res IS NOT NULL AND p_object IS NOT NULL
 AND NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a WHERE a.object_id=p_object OR (p_kind='applicant' AND a.applicant_reservation_id=p_res) OR (p_kind='output' AND a.output_reservation_id=p_res))
 AND NOT EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions m WHERE m.object_id=p_object OR (p_kind='applicant' AND m.applicant_reservation_id=p_res) OR (p_kind='output' AND m.output_reservation_id=p_res))
 AND CASE WHEN p_kind='applicant' THEN
  EXISTS(SELECT 1 FROM tw_identity.attachment_reservations x WHERE x.id=p_res AND x.object_id=p_object AND x.released_at IS NULL AND x.cleanup_requested_at IS NULL AND x.cleanup_key IS NULL)
  AND NOT EXISTS(SELECT 1 FROM tw_identity.attachment_transfer_attempts t WHERE t.reservation_id=p_res)
  AND NOT EXISTS(SELECT 1 FROM tw_identity.committed_attachments c WHERE c.reservation_id=p_res)
 ELSE EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations x WHERE x.id=p_res AND x.object_id=p_object AND x.released_at IS NULL AND x.attempt_id IS NULL AND x.generation IS NULL AND x.committed_at IS NULL AND x.cleanup_requested_at IS NULL AND x.cleanup_key IS NULL)
 END,false)
$claim$;
REVOKE ALL ON FUNCTION tw_identity.unclaimed_file_reservation_v3(text,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO, YMD'
AS $function$
DECLARE before_row jsonb;after_row jsonb;old_org uuid;new_org uuid;org uuid;delta bigint;aid uuid;remaining bigint;allocated bigint:=0;consumed bigint:=0;released bigint:=0;sid uuid;case_reserve boolean:=false;case_finish boolean:=false;aux_attempt uuid;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
 -- Organization deletion is governed by existing domain foreign keys and
 -- authorization. Its quota row is removed by the FK; do not recreate it.
 IF TG_TABLE_NAME='organizations' AND TG_OP='DELETE' THEN RETURN NULL;END IF;
 IF TG_OP IN ('UPDATE','DELETE') THEN before_row:=to_jsonb(OLD);old_org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,before_row);END IF;
 IF TG_OP IN ('INSERT','UPDATE') THEN after_row:=to_jsonb(NEW);new_org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,after_row);END IF;
 IF TG_OP='UPDATE' AND old_org IS DISTINCT FROM new_org THEN RAISE EXCEPTION 'Organization quota scope cannot change' USING errcode='23514';END IF;
 org:=coalesce(new_org,old_org);
 IF org IS NULL THEN RETURN NULL;END IF;
 delta:=coalesce(tw_identity.database_quota_row_bytes_v1(after_row),0)-coalesce(tw_identity.database_quota_row_bytes_v1(before_row),0);
 IF TG_TABLE_NAME='organizations' AND TG_OP='INSERT' THEN INSERT INTO tw_identity.organization_database_quota_v1(org_id) VALUES(org);END IF;
 -- Canonical attempt and dispatch rows draw down their own durable completion
 -- reserve. Other lifecycle rows still need explicit integration before hard
 -- enforcement can be enabled. Do not release unknown work on timeout.
 IF TG_TABLE_NAME IN ('storage_attempts_v2','storage_dispatch_v2') THEN
  aid:=coalesce((after_row->>'attempt_id')::uuid,(before_row->>'attempt_id')::uuid);
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organization quota unavailable' USING errcode='23514';END IF;
  IF TG_TABLE_NAME='storage_attempts_v2' AND TG_OP='INSERT' THEN
   allocated:=65536::bigint+4096::bigint*(CASE WHEN after_row->>'transfer_kind'='multipart' THEN (after_row->>'part_count')::bigint+2 ELSE 1 END);
   IF allocated NOT BETWEEN 69632 AND 41033728 THEN RAISE EXCEPTION 'Invalid completion reserve geometry' USING errcode='23514';END IF;
   INSERT INTO tw_identity.database_attempt_completion_v1(attempt_id,org_id,initial_bytes,remaining_bytes) VALUES(aid,org,allocated,allocated);
  END IF;
  SELECT remaining_bytes INTO STRICT remaining FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aid AND org_id=org FOR UPDATE;
  consumed:=least(greatest(delta,0),remaining);
  IF TG_TABLE_NAME='storage_attempts_v2' AND TG_OP='UPDATE' AND before_row->>'published_at' IS NULL AND after_row->>'published_at' IS NOT NULL THEN
   released:=remaining-consumed;
  END IF;
  UPDATE tw_identity.database_attempt_completion_v1 SET remaining_bytes=remaining-consumed-released WHERE attempt_id=aid;
 END IF;
 -- Attribute exact auxiliary receipt rows to the original canonical attempt.
 -- Claim creation occurs before the canonical attempt row, so that initial
 -- charge is ordinary admission; only post-claim growth can consume its hold.
 IF TG_TABLE_NAME='attachment_transfer_attempts' AND TG_OP='UPDATE' THEN
  IF before_row->>'state' IS DISTINCT FROM after_row->>'state' OR before_row->>'generation' IS DISTINCT FROM after_row->>'generation' THEN
   SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
    WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.applicant_reservation_id=(after_row->>'reservation_id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
  END IF;
 ELSIF TG_TABLE_NAME='committed_attachments' AND TG_OP='INSERT' THEN
  SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
   WHERE a.applicant_reservation_id=(after_row->>'reservation_id')::uuid AND a.phase='stored' AND a.published_at IS NULL AND a.cleaned_at IS NULL;
 ELSIF TG_TABLE_NAME='approval_output_reservations' AND TG_OP='UPDATE' THEN
  IF (before_row->>'generation' IS NULL AND after_row->>'generation' IS NOT NULL)
   OR (before_row->>'committed_at' IS NULL AND after_row->>'committed_at' IS NOT NULL) THEN
   SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
    WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.output_reservation_id=(after_row->>'id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
  END IF;
 ELSIF TG_TABLE_NAME='storage_recovery_jobs_v2' AND TG_OP IN ('INSERT','UPDATE') THEN
  SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
   WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
 END IF;
 IF aux_attempt IS NOT NULL AND delta>0 THEN
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  SELECT remaining_bytes INTO STRICT remaining FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aux_attempt AND org_id=org FOR UPDATE;
  consumed:=least(delta,remaining);
  UPDATE tw_identity.database_attempt_completion_v1 SET remaining_bytes=remaining-consumed WHERE attempt_id=aux_attempt;
 END IF;
 -- Case reserves are deliberately separate from provider attempt reserves.
 -- Metadata edits, new attachments, form edits and unrelated audit events
 -- cannot draw down a case's completion budget.
 IF TG_TABLE_NAME='data_submissions' THEN
  sid:=coalesce((after_row->>'id')::uuid,(before_row->>'id')::uuid);
  IF TG_OP='INSERT' THEN
   IF after_row->>'status'='draft' THEN
    allocated:=32768;
    PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
    INSERT INTO tw_identity.database_case_completion_v1(submission_id,org_id,initial_bytes,remaining_bytes) VALUES(sid,org,allocated,allocated);
   END IF;
  ELSIF TG_OP='UPDATE' AND before_row->>'status'='draft' AND after_row->>'status' IN ('submitted','discarded') THEN
   case_reserve:=true;
  END IF;
 ELSIF TG_TABLE_NAME IN ('data_case_events','data_case_workflow') THEN
  sid:=coalesce((after_row->>'submission_id')::uuid,(before_row->>'submission_id')::uuid);
  case_reserve:=true;
 ELSIF TG_TABLE_NAME='audit' AND TG_OP='INSERT' AND after_row->>'event' IN ('data_submission_received','data_draft_discarded','data_case_start_review','data_case_approve','data_case_reject','data_case_close') THEN
  sid:=(after_row->>'target_id')::uuid;
  case_reserve:=true;
  case_finish:=after_row->>'event' IN ('data_draft_discarded','data_case_close');
 END IF;
 IF case_reserve THEN
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  SELECT remaining_bytes INTO remaining FROM tw_identity.database_case_completion_v1 WHERE submission_id=sid AND org_id=org FOR UPDATE;
  IF FOUND THEN
   consumed:=least(greatest(delta,0),remaining);
   IF case_finish THEN released:=remaining-consumed;END IF;
   UPDATE tw_identity.database_case_completion_v1 SET remaining_bytes=remaining-consumed-released WHERE submission_id=sid;
  ELSIF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND enforcement_enabled) THEN
   RAISE EXCEPTION 'Case completion reserve unavailable' USING errcode='23514';
  END IF;
 END IF;
 IF delta=0 AND allocated=0 AND consumed=0 AND released=0 THEN RETURN NULL;END IF;
 UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=q.used_bytes+delta,reserved_bytes=q.reserved_bytes+allocated-consumed-released
 WHERE q.org_id=org AND q.used_bytes+delta>=0
 AND q.reserved_bytes+allocated-consumed-released>=0
 AND (delta+allocated-consumed-released<=0 OR NOT q.enforcement_enabled OR (q.limit_bytes IS NOT NULL AND q.used_bytes+q.reserved_bytes+delta+allocated-consumed-released<=q.limit_bytes));
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Organization database capacity unavailable' USING errcode='23514';
 END IF;
 RETURN NULL;
END $function$
;
CREATE OR REPLACE FUNCTION tw_identity.storage_retain_attempt_charge_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF tg_op='UPDATE' THEN
  IF new.released_at IS NOT DISTINCT FROM old.released_at THEN RETURN new;END IF;
 END IF;
 IF tg_table_schema<>'tw_identity' OR tg_table_name NOT IN ('attachment_reservations','approval_output_reservations') THEN RAISE EXCEPTION 'Unexpected retention trigger';END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a WHERE (tg_table_name='attachment_reservations' AND a.applicant_reservation_id=old.id) OR (tg_table_name='approval_output_reservations' AND a.output_reservation_id=old.id) OR a.object_id=old.object_id)
 THEN RAISE EXCEPTION 'Attempted reservation capacity retained' USING errcode='40001';END IF;
 IF tg_op='DELETE' THEN RETURN old;END IF;RETURN new;
END $function$
;
REVOKE ALL ON FUNCTION tw_identity.storage_retain_attempt_charge_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE OR REPLACE FUNCTION tw_identity.request_attachment_removal(p_submission uuid, p_res uuid, p_revision integer, p_confirm boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); r tw_identity.attachment_reservations%rowtype; d tw_identity.data_submissions%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
begin
 perform tw_identity.require_attachment_planning();
 if p_confirm is distinct from true or p_revision is null then raise exception 'Confirmation required' using errcode='22023';end if;
 select * into r from tw_identity.attachment_reservations where id=p_res and submission_id=p_submission and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=r.org_id for update;
 perform 1 from tw_identity.groups where org_id=r.org_id and id=r.group_id for update;
 select * into d from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
 select * into strict r from tw_identity.attachment_reservations where id=p_res for update;
 if d.revision<>p_revision then raise exception 'Revision conflict' using errcode='40001';end if;
 if r.released_at is not null or r.cleanup_requested_at is not null then return tw_identity.my_attachment_status(p_submission);end if;
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
 if tw_identity.unclaimed_file_reservation_v3('applicant',r.id,r.object_id) then
  update tw_identity.attachment_reservations set released_at=clock_timestamp(),release_reason='never_claimed' where id=r.id;
 else
  -- The current user-session path is cancellation-only. Existing attempted
  -- uploads cannot be routed into the obsolete cleanup worker.
  raise exception 'Attempted file requires verified recovery or removal' using errcode='40001';
 end if;
 update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=d.id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,r.org_id,'attachment_removal_requested',d.id);
 return tw_identity.my_attachment_status(p_submission);
end $function$
;
CREATE OR REPLACE FUNCTION tw_identity.my_attachment_status(p_submission uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; allowed boolean;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status<>'discarded';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 allowed:=coalesce(r.status='draft' and tw_identity.destination_accepts_new_files(v.destination_id) and r.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)
 and tw_identity.native_applicant_eligible(r.org_id,r.group_id)
 and exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots)
 and exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and d.enabled and d.verified_at is not null and d.mode=v.mode),false);
 return jsonb_build_object('submissionId',r.id,'revision',r.revision,'ruleVersion',r.rule_version,'canUpload',allowed,'cleanupAvailable',r.status='draft','slots',coalesce(v.slots,'[]'::jsonb),
 'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
 'status',case when x.cleanup_requested_at is not null then 'removal_pending' when c.id is not null and t.state='committed' then 'committed' when t.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,'attachmentId',case when x.cleanup_requested_at is null then c.id else null end,'canRemove',r.status='draft' and x.cleanup_requested_at is null and tw_identity.unclaimed_file_reservation_v3('applicant',x.id,x.object_id)) order by x.created_at,x.id)
 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and x.applicant_id=a and x.released_at is null),'[]'::jsonb));
end $function$
;
CREATE OR REPLACE FUNCTION tw_identity.my_attachment_page(p_submission uuid, p_revision integer, p_after uuid, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor();r tw_identity.data_submissions%rowtype;v tw_identity.attachment_rule_versions%rowtype;summary jsonb;result jsonb;cleanup boolean;
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and draft_attachment_pages_enabled) then raise exception 'Draft pages unavailable' using errcode='42501';end if;
 if p_revision is null or p_revision<1 or p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Invalid page request' using errcode='22023';end if;
 summary:=tw_identity.my_attachment_readiness(p_submission);
 if (summary->>'revision')::integer<>p_revision then raise exception 'Draft revision changed' using errcode='40001';end if;
 select * into strict r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft';
 select * into strict v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 cleanup:=true; -- cancel-only; each reservation is independently checked
 with lookahead as materialized (
  select x.id as reservation_id,x.object_id,x.slot_id,x.expected_bytes,x.expected_mime,x.expires_at,x.cleanup_requested_at,
   t.reservation_id as transfer_id,t.state,c.id as attachment_id
  from tw_identity.attachment_reservations x
  left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id
  left join tw_identity.committed_attachments c on c.reservation_id=x.id
  where x.submission_id=r.id and x.applicant_id=a and x.released_at is null and (p_after is null or x.id>p_after)
  order by x.id limit p_limit+1
 ), visible as (select * from lookahead order by reservation_id limit p_limit)
 select jsonb_build_object('summary',summary,'slots',v.slots,'cleanupAvailable',cleanup,
  'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.reservation_id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,
   'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
   'status',case when x.cleanup_requested_at is not null then 'removal_pending' when x.attachment_id is not null and x.state='committed' then 'committed' when x.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,
   'attachmentId',case when x.cleanup_requested_at is null and x.state='committed' then x.attachment_id else null end,
   'canRemove',cleanup and x.cleanup_requested_at is null and tw_identity.unclaimed_file_reservation_v3('applicant',x.reservation_id,x.object_id)) order by x.reservation_id) from visible x),'[]'::jsonb),
  'nextCursor',case when (select count(*) from lookahead)>p_limit then (select reservation_id from visible order by reservation_id desc limit 1) else null end)
 into result;
 return result;
end $function$
;
CREATE OR REPLACE FUNCTION tw_identity.cancel_unclaimed_output(p_draft uuid, p_res uuid, p_revision integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d tw_identity.approval_output_drafts%rowtype;r tw_identity.approval_output_reservations%rowtype;
begin
 d:=tw_identity.output_draft_context(p_draft,p_revision);
 select * into r from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id for update;
 if not found or r.attempt_id is not null or not tw_identity.unclaimed_file_reservation_v3('output',r.id,r.object_id) then raise exception 'Output cleanup required' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
 update tw_identity.approval_output_reservations set released_at=clock_timestamp() where id=r.id and released_at is null;
end $function$
;
