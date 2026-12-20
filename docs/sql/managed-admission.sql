-- Require a live group and matching destination at the last database boundary.
-- The existing zz_database_quota_v1 triggers serialize on the organization
-- quota row and check the paid term and total allocation for file policies.
-- Run afterwards, before commit. Leave release, completion and cleanup alone.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

CREATE FUNCTION tw_identity.guard_managed_admission_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $guard$
DECLARE source_org uuid; source_group uuid; storage_mode text;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_OP<>'INSERT' OR TG_WHEN<>'AFTER' OR TG_LEVEL<>'ROW'
  OR TG_TABLE_NAME NOT IN ('attachment_reservations','approval_output_reservations','storage_attempts_v2')
 THEN RAISE EXCEPTION 'Invalid storage admission context' USING errcode='42501'; END IF;

 SELECT mode INTO storage_mode FROM tw_identity.attachment_destinations WHERE id=NEW.destination_id;
 IF storage_mode='byos' THEN RETURN NULL; END IF;
 IF storage_mode IS DISTINCT FROM 'talaworks_managed'
 THEN RAISE EXCEPTION 'Storage destination unavailable' USING errcode='42501'; END IF;

 CASE TG_TABLE_NAME
 WHEN 'attachment_reservations' THEN
  source_org:=NEW.org_id;
  source_group:=NEW.group_id;
 WHEN 'approval_output_reservations' THEN
  SELECT s.org_id,s.group_id INTO source_org,source_group
  FROM tw_identity.approval_output_drafts a JOIN tw_identity.data_submissions s ON s.id=a.submission_id
  WHERE a.id=NEW.draft_id;
 WHEN 'storage_attempts_v2' THEN
  SELECT s.org_id,s.group_id INTO source_org,source_group
  FROM tw_identity.data_submissions s WHERE s.id=NEW.submission_id;
 END CASE;

 IF NOT EXISTS(
  SELECT FROM tw_identity.attachment_destinations d
  JOIN tw_identity.organizations o ON o.id=d.org_id AND o.status='active'
  JOIN tw_identity.groups g ON g.org_id=o.id AND g.id=d.group_id AND g.status='active'
  JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=o.id AND q.enforcement_enabled AND q.policy_mode='files'
  JOIN tw_identity.managed_destination_bindings b ON b.destination_id=d.id AND b.provider='b2_native_v4'
  JOIN tw_identity.storage_destination_budget_v2 z ON z.destination_id=d.id
  WHERE d.id=NEW.destination_id AND d.org_id=source_org AND d.group_id=source_group
   AND d.mode='talaworks_managed' AND d.enabled AND d.verified_at<=clock_timestamp()
 ) THEN RAISE EXCEPTION 'Managed storage unavailable for this group' USING errcode='42501'; END IF;
 RETURN NULL;
END $guard$;
REVOKE ALL ON FUNCTION tw_identity.guard_managed_admission_v1() FROM PUBLIC,anon,authenticated,service_role;

CREATE TRIGGER zzz_managed_admission_v1 AFTER INSERT ON tw_identity.attachment_reservations
 FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_managed_admission_v1();
CREATE TRIGGER zzz_managed_admission_v1 AFTER INSERT ON tw_identity.approval_output_reservations
 FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_managed_admission_v1();
CREATE TRIGGER zzz_managed_admission_v1 AFTER INSERT ON tw_identity.storage_attempts_v2
 FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_managed_admission_v1();
