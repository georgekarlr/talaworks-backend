-- INACTIVE SOURCE CANDIDATE: alternative to 13D17, never run both.
-- D3-aware baseline for the complete reviewed D2 + canonical ledger + D3 schema.
-- No new entitlement, activation, privileges or service configuration.
-- Requires explicit schema reconciliation; do not apply as an upgrade to an installed meter.
-- 13D17: shared PostgreSQL organization logical quota, inactive enforcement.
-- Logical UTF-8 JSONB row representation v1; no physical-provider meter.
-- Migration locks tenant-owned relations only during baseline accounting.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO, YMD';
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 IF (SELECT array_agg(c.relname::text ORDER BY c.relname COLLATE "C") FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p')) IS DISTINCT FROM ARRAY['approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','challenge_config','challenges','committed_attachments','data_case_events','data_case_workflow','data_intake_gate','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','identities','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','principals','storage_attempt_budget_v2','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_retained_capacity_v2','workflow_admissions','workflow_applications','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits']
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p') AND (c.relowner<>'postgres'::regrole OR NOT c.relrowsecurity OR c.relforcerowsecurity OR c.relkind<>'r'))
 THEN RAISE EXCEPTION 'Quota attribution inventory changed';END IF;
END $preflight$;
LOCK TABLE tw_identity.approval_output_drafts,
 tw_identity.approval_output_releases,
 tw_identity.approval_output_reservations,
 tw_identity.approval_output_rule_versions,
 tw_identity.attachment_destinations,
 tw_identity.attachment_reservations,
 tw_identity.attachment_rule_versions,
 tw_identity.attachment_transfer_attempts,
 tw_identity.audit,
 tw_identity.byos_destination_bindings,
 tw_identity.committed_attachments,
 tw_identity.data_case_events,
 tw_identity.data_case_workflow,
 tw_identity.data_submissions,
 tw_identity.group_applicants,
 tw_identity.group_attachment_plans,
 tw_identity.group_grants,
 tw_identity.group_intake_settings,
 tw_identity.groups,
 tw_identity.intake_rule_versions,
 tw_identity.invitations,
 tw_identity.managed_destination_bindings,
 tw_identity.memberships,
 tw_identity.multipart_upload_parts,
 tw_identity.multipart_upload_sessions,
 tw_identity.organizations,
 tw_identity.storage_attempts_v2,
 tw_identity.storage_destination_budget_v2,
 tw_identity.storage_dispatch_v2,
 tw_identity.storage_object_identity_v2,
 tw_identity.storage_recovery_jobs_v2,
 tw_identity.workflow_admissions,
 tw_identity.workflow_applications,
 tw_identity.workflow_attachment_reservation_receipts,
 tw_identity.workflow_attachment_reservations,
 tw_identity.workflow_chat_entries,
 tw_identity.workflow_forms,
 tw_identity.workflow_optional_closures,
 tw_identity.workflow_owner_deletions,
 tw_identity.workflow_route_acceptances,
 tw_identity.workflow_routes,
 tw_identity.workflow_step_assignments,
 tw_identity.workflow_step_instances,
 tw_identity.workflow_steps,
 tw_identity.workflow_submission_units,
 tw_identity.workflow_transition_receipts,
 tw_identity.workflow_versions,
 tw_identity.workflow_visits IN SHARE ROW EXCLUSIVE MODE;

-- Null additional_gb means no confirmed standard subscription entitlement.
-- A confirmed base subscription may later set additional_gb=0.
-- Enforcement cannot be enabled without a confirmed allowance. It remains
-- disabled until lifecycle reservations and payment fulfillment are integrated.
CREATE TABLE tw_identity.organization_database_quota_v1(
 org_id uuid PRIMARY KEY REFERENCES tw_identity.organizations(id) ON DELETE CASCADE,
 used_bytes bigint NOT NULL DEFAULT 0 CHECK(used_bytes BETWEEN 0 AND 9007199254740991),
 reserved_bytes bigint NOT NULL DEFAULT 0 CHECK(reserved_bytes BETWEEN 0 AND 9007199254740991),
 additional_gb integer CHECK(additional_gb BETWEEN 0 AND 100000),
 limit_bytes bigint GENERATED ALWAYS AS ((1::bigint+additional_gb::bigint)*1000000000::bigint) STORED,
 enforcement_enabled boolean NOT NULL DEFAULT false,
 CHECK(used_bytes+reserved_bytes<=9007199254740991),
 CHECK(NOT enforcement_enabled OR additional_gb IS NOT NULL)
);
ALTER TABLE tw_identity.organization_database_quota_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.organization_database_quota_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- No caller-controlled table selection or dynamic SQL. Existing parent keys
-- supply organization scope. Only global audit rows are intentionally uncharged.
CREATE FUNCTION tw_identity.database_quota_scope_v1(p_table text,p_row jsonb)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $scope$
DECLARE o uuid;
BEGIN
 IF p_row IS NULL OR jsonb_typeof(p_row)<>'object' THEN RAISE EXCEPTION 'Invalid quota row' USING errcode='23514';END IF;
 CASE
 WHEN p_table='organizations' THEN o:=(p_row->>'id')::uuid;
 WHEN p_table IN ('approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','audit','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','memberships') THEN o:=(p_row->>'org_id')::uuid;
 WHEN p_table IN ('approval_output_drafts','approval_output_releases','data_case_events','data_case_workflow','multipart_upload_sessions','storage_attempts_v2') THEN
  SELECT s.org_id INTO o FROM tw_identity.data_submissions s WHERE s.id=(p_row->>'submission_id')::uuid;
 WHEN p_table IN ('byos_destination_bindings','managed_destination_bindings','storage_destination_budget_v2','storage_object_identity_v2') THEN
  SELECT d.org_id INTO o FROM tw_identity.attachment_destinations d WHERE d.id=(p_row->>'destination_id')::uuid;
 WHEN p_table IN ('attachment_transfer_attempts','committed_attachments') THEN
  SELECT r.org_id INTO o FROM tw_identity.attachment_reservations r WHERE r.id=(p_row->>'reservation_id')::uuid;
 WHEN p_table IN ('storage_dispatch_v2','storage_recovery_jobs_v2') THEN
  SELECT s.org_id INTO o FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id WHERE a.attempt_id=(p_row->>'attempt_id')::uuid;
 WHEN p_table='approval_output_reservations' THEN
  SELECT s.org_id INTO o FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE d.id=(p_row->>'draft_id')::uuid;
 WHEN p_table='multipart_upload_parts' THEN
  SELECT s.org_id INTO o FROM tw_identity.multipart_upload_sessions m JOIN tw_identity.data_submissions s ON s.id=m.submission_id WHERE m.id=(p_row->>'session_id')::uuid;
 WHEN p_table IN ('workflow_admissions','workflow_applications','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') THEN o:=(p_row->>'org_id')::uuid;
 WHEN p_table='workflow_optional_closures' THEN
  SELECT u.org_id INTO o FROM tw_identity.workflow_submission_units u
   WHERE u.visit_id=(p_row->>'visit_id')::uuid AND u.id=(p_row->>'submission_id')::uuid;
 WHEN p_table='workflow_attachment_reservation_receipts' THEN
  SELECT r.org_id INTO o FROM tw_identity.workflow_attachment_reservations r WHERE r.id=(p_row->>'reservation_id')::uuid;
 ELSE RAISE EXCEPTION 'Unmapped quota relation' USING errcode='23514';
 END CASE;
 IF o IS NULL AND NOT (p_table='audit' AND p_row ? 'org_id' AND p_row->'org_id'='null'::jsonb) THEN RAISE EXCEPTION 'Missing quota organization' USING errcode='23514';END IF;
 RETURN o;
END $scope$;
CREATE FUNCTION tw_identity.database_quota_row_bytes_v1(p_row jsonb)
RETURNS bigint LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path='' AS $bytes$
 SELECT octet_length(convert_to(p_row::text,'UTF8'))::bigint
$bytes$;
REVOKE ALL ON FUNCTION tw_identity.database_quota_scope_v1(text,jsonb),tw_identity.database_quota_row_bytes_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Meter existing records exactly once while writes are excluded. No raw
-- row contents leave PostgreSQL. No entitlement is provisioned by this scan.
INSERT INTO tw_identity.organization_database_quota_v1(org_id) SELECT id FROM tw_identity.organizations;
WITH all_charges AS (
 SELECT tw_identity.database_quota_scope_v1('approval_output_drafts',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.approval_output_drafts t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('approval_output_releases',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.approval_output_releases t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('approval_output_reservations',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.approval_output_reservations t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('approval_output_rule_versions',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.approval_output_rule_versions t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('attachment_destinations',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.attachment_destinations t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('attachment_reservations',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.attachment_reservations t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('attachment_rule_versions',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.attachment_rule_versions t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('attachment_transfer_attempts',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.attachment_transfer_attempts t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('audit',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.audit t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('byos_destination_bindings',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.byos_destination_bindings t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('committed_attachments',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.committed_attachments t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('data_case_events',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.data_case_events t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('data_case_workflow',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.data_case_workflow t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('data_submissions',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.data_submissions t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('group_applicants',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.group_applicants t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('group_attachment_plans',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.group_attachment_plans t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('group_grants',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.group_grants t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('group_intake_settings',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.group_intake_settings t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('groups',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.groups t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('intake_rule_versions',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.intake_rule_versions t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('invitations',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.invitations t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('managed_destination_bindings',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.managed_destination_bindings t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('memberships',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.memberships t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('multipart_upload_parts',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.multipart_upload_parts t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('multipart_upload_sessions',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.multipart_upload_sessions t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('organizations',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.organizations t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('storage_attempts_v2',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.storage_attempts_v2 t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('storage_destination_budget_v2',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.storage_destination_budget_v2 t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('storage_dispatch_v2',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.storage_dispatch_v2 t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('storage_object_identity_v2',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.storage_object_identity_v2 t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('storage_recovery_jobs_v2',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.storage_recovery_jobs_v2 t

 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_admissions',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_admissions t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_applications',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_applications t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_attachment_reservation_receipts',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_attachment_reservation_receipts t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_attachment_reservations',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_attachment_reservations t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_chat_entries',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_chat_entries t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_forms',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_forms t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_optional_closures',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_optional_closures t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_owner_deletions',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_owner_deletions t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_route_acceptances',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_route_acceptances t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_routes',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_routes t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_step_assignments',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_step_assignments t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_step_instances',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_step_instances t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_steps',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_steps t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_submission_units',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_submission_units t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_transition_receipts',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_transition_receipts t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_versions',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_versions t
 UNION ALL
 SELECT tw_identity.database_quota_scope_v1('workflow_visits',to_jsonb(t)) AS org_id,tw_identity.database_quota_row_bytes_v1(to_jsonb(t)) AS bytes FROM tw_identity.workflow_visits t
), totals AS (
 SELECT org_id,sum(bytes)::bigint AS bytes FROM all_charges WHERE org_id IS NOT NULL GROUP BY org_id
)
UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=t.bytes FROM totals t WHERE t.org_id=q.org_id;

-- An AFTER row trigger runs with its fixed function owner's rights only
-- for accounting. It does not authorize, modify or return tenant records.
-- All original domain permissions and RLS remain in force. A single
-- organization row serializes deltas; unrelated organizations do not
-- share a lock. No transaction is held open for external provider I/O.
CREATE FUNCTION tw_identity.account_database_quota_v1()
RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' SET timezone='UTC' SET datestyle='ISO, YMD' AS $meter$
DECLARE before_row jsonb;after_row jsonb;old_org uuid;new_org uuid;org uuid;delta bigint;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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
 IF delta=0 THEN RETURN NULL;END IF;
 UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=q.used_bytes+delta
 WHERE q.org_id=org AND q.used_bytes+delta>=0
 AND (delta<=0 OR NOT q.enforcement_enabled OR (q.limit_bytes IS NOT NULL AND q.used_bytes+q.reserved_bytes+delta<=q.limit_bytes));
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Organization database capacity unavailable' USING errcode='23514';
 END IF;
 RETURN NULL;
END $meter$;
CREATE FUNCTION tw_identity.deny_unmetered_database_truncate_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $truncate$
BEGIN
 RAISE EXCEPTION 'Truncation is incompatible with organization quota accounting' USING errcode='42501';
END $truncate$;
REVOKE ALL ON FUNCTION tw_identity.account_database_quota_v1(),tw_identity.deny_unmetered_database_truncate_v1() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.approval_output_drafts FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.approval_output_drafts FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.approval_output_releases FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.approval_output_releases FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.approval_output_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.approval_output_reservations FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.approval_output_rule_versions FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.approval_output_rule_versions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.attachment_destinations FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.attachment_destinations FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.attachment_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.attachment_reservations FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.attachment_rule_versions FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.attachment_rule_versions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.attachment_transfer_attempts FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.attachment_transfer_attempts FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.audit FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.audit FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.byos_destination_bindings FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.byos_destination_bindings FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.committed_attachments FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.committed_attachments FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.data_case_events FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.data_case_events FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.data_case_workflow FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.data_case_workflow FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.data_submissions FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.data_submissions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.group_applicants FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.group_applicants FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.group_attachment_plans FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.group_attachment_plans FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.group_grants FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.group_grants FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.group_intake_settings FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.group_intake_settings FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.groups FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.groups FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.intake_rule_versions FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.intake_rule_versions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.invitations FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.invitations FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.managed_destination_bindings FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.managed_destination_bindings FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.memberships FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.memberships FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.multipart_upload_parts FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.multipart_upload_parts FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.multipart_upload_sessions FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.multipart_upload_sessions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.organizations FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.organizations FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.storage_attempts_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.storage_attempts_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.storage_destination_budget_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.storage_destination_budget_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.storage_dispatch_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.storage_dispatch_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.storage_object_identity_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.storage_object_identity_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.storage_recovery_jobs_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.storage_recovery_jobs_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_admissions FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_admissions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_applications FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_applications FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_attachment_reservation_receipts FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_attachment_reservation_receipts FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_attachment_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_attachment_reservations FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_chat_entries FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_chat_entries FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_forms FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_forms FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_optional_closures FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_optional_closures FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_owner_deletions FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_owner_deletions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_route_acceptances FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_route_acceptances FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_routes FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_routes FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_step_assignments FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_step_assignments FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_step_instances FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_step_instances FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_steps FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_steps FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_submission_units FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_submission_units FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_transition_receipts FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_transition_receipts FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_versions FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_versions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_visits FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_visits FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.organization_database_quota_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();

-- Closed owner projection for a future authenticated fixed RPC.
-- A plan quote is never represented as actual capacity.
CREATE FUNCTION tw_identity.organization_database_capacity_v1(p_org uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $capacity$
DECLARE a uuid:=tw_identity.actor();result jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=p_org AND o.owner_id=a AND o.status='active' AND m.status='active') THEN RAISE EXCEPTION 'Access denied' USING errcode='42501';END IF;
 SELECT jsonb_build_object('organizationId',q.org_id,'measurementVersion','logical-json-v1','includedGb',CASE WHEN q.additional_gb IS NOT NULL THEN 1 ELSE NULL END,'additionalGb',q.additional_gb,'extensionMonthlyCents',q.additional_gb::bigint*100,'limitBytes',q.limit_bytes,'usedBytes',q.used_bytes,'reservedBytes',q.reserved_bytes,'availableBytes',CASE WHEN q.limit_bytes IS NULL THEN NULL ELSE greatest(0,q.limit_bytes-q.used_bytes-q.reserved_bytes) END,'enforcementEnabled',q.enforcement_enabled)
 INTO STRICT result FROM tw_identity.organization_database_quota_v1 q WHERE q.org_id=p_org;
 RETURN result;
END $capacity$;
REVOKE ALL ON FUNCTION tw_identity.organization_database_capacity_v1(uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
