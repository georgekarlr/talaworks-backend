-- Source-only cancellation/metadata subset of 13D20D; not a migration runner.
-- Original source 061cdae4fd9b6907623b73e5d57b55412edda2fc. Retain inactive guard and prerequisites.
-- Quota trigger and retention changes omitted; reconcile separately.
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
