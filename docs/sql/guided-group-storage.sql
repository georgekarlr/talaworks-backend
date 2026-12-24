-- Only the verified setup transaction can enroll a paid organization from the API.
SET LOCAL lock_timeout='4s';
CREATE TABLE tw_attachment_http_private.group_setup_scope_v1(tx xid8 PRIMARY KEY,org_id uuid NOT NULL,actor uuid NOT NULL);
ALTER TABLE tw_attachment_http_private.group_setup_scope_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_attachment_http_private.group_setup_scope_v1 FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION tw_identity.guard_data_only_quota_activation_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE allowance bigint; database_limit bigint;
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.enforcement_enabled OR NEW.policy_mode<>'data_only' THEN RAISE EXCEPTION 'Enroll quota after organization creation' USING errcode='42501';END IF;
  RETURN NEW;
 END IF;
 IF OLD.enforcement_enabled AND (NOT NEW.enforcement_enabled OR NEW.policy_mode IS DISTINCT FROM OLD.policy_mode) THEN RAISE EXCEPTION 'Quota policy transition requires migration' USING errcode='42501';END IF;
 IF NOT NEW.enforcement_enabled AND NEW.policy_mode IS DISTINCT FROM OLD.policy_mode THEN RAISE EXCEPTION 'Set mode only on enrollment' USING errcode='42501';END IF;
 IF NOT OLD.enforcement_enabled AND NEW.enforcement_enabled THEN
  -- additional_gb is the immutable package quantity for this enrollment.
  -- Include active extensions only in the computed limit, never in that field.
  SELECT (1::bigint+c.extra_db)*1000000000 INTO database_limit
  FROM tw_billing_private.storage_capacity_v1(NEW.org_id,clock_timestamp()) c
  WHERE c.base_db=NEW.additional_gb;
  IF current_user<>'postgres' OR (session_user<>'postgres' AND NOT (
    session_user='authenticator' AND current_setting('role',true)='authenticated'
    AND NEW.policy_mode='files' AND EXISTS (
     SELECT FROM tw_attachment_http_private.group_setup_scope_v1 x
     WHERE x.tx=pg_current_xact_id() AND x.org_id=NEW.org_id AND x.actor=tw_identity.actor())))
   OR database_limit IS NULL
   OR NEW.used_bytes+NEW.reserved_bytes>database_limit
   OR EXISTS(SELECT 1 FROM tw_identity.data_submissions s WHERE s.org_id=NEW.org_id AND s.status IN ('draft','submitted')
    AND NOT EXISTS(SELECT 1 FROM tw_identity.data_case_workflow w WHERE w.submission_id=s.id AND w.state='closed')
    AND NOT EXISTS(SELECT 1 FROM tw_identity.database_case_completion_v1 c WHERE c.submission_id=s.id AND c.org_id=s.org_id))
  THEN RAISE EXCEPTION 'Paid quota enrollment unavailable' USING errcode='42501';END IF;
  IF NEW.policy_mode='data_only' THEN
   IF tw_billing_private.paid_database_term_matches_v2(NEW.org_id,NEW.additional_gb) IS DISTINCT FROM true
    OR EXISTS(SELECT 1 FROM tw_identity.attachment_destinations WHERE org_id=NEW.org_id)
    OR EXISTS(SELECT 1 FROM tw_identity.group_attachment_plans WHERE org_id=NEW.org_id AND mode<>'none')
    OR EXISTS(SELECT 1 FROM tw_identity.attachment_rule_versions WHERE org_id=NEW.org_id)
    OR EXISTS(SELECT 1 FROM tw_identity.approval_output_rule_versions WHERE org_id=NEW.org_id AND policy<>'status_only')
    OR EXISTS(SELECT 1 FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE s.org_id=NEW.org_id)
   THEN RAISE EXCEPTION 'Data-only quota enrollment unavailable' USING errcode='42501';END IF;
  ELSE
   allowance:=tw_billing_private.paid_managed_bytes_v3(NEW.org_id,NEW.additional_gb);
   -- Initial file enrollment only: no historical file reservation, output
   -- draft or legacy attempt needing a transition/backfill.
   IF allowance IS NULL
    OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_destinations WHERE org_id=NEW.org_id)
    OR (SELECT coalesce(sum(quota_bytes),0) FROM tw_identity.attachment_destinations WHERE org_id=NEW.org_id AND mode='talaworks_managed')>allowance
    OR EXISTS(SELECT 1 FROM tw_identity.attachment_destinations d WHERE d.org_id=NEW.org_id AND (
     NOT EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2 b WHERE b.destination_id=d.id)
     OR (d.mode='talaworks_managed' AND NOT EXISTS(SELECT 1 FROM tw_identity.managed_destination_bindings b WHERE b.destination_id=d.id))
     OR (d.mode='byos' AND NOT EXISTS(SELECT 1 FROM tw_identity.byos_destination_bindings b WHERE b.destination_id=d.id))))
    OR EXISTS(SELECT 1 FROM tw_identity.attachment_reservations WHERE org_id=NEW.org_id)
    OR EXISTS(SELECT 1 FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE s.org_id=NEW.org_id)
    OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id WHERE s.org_id=NEW.org_id)
   THEN RAISE EXCEPTION 'Initial file quota enrollment unavailable' USING errcode='42501';END IF;
  END IF;
 END IF;
 RETURN NEW;
END $function$
;

CREATE FUNCTION tw_attachment_http_private.allocate_paused_group_v1(
 org uuid, grp uuid, dst uuid, amount bigint, fingerprint_value text, actor uuid
) RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $allocate$
DECLARE enrolled boolean; held bigint; attempts integer;
BEGIN
 SELECT enforcement_enabled INTO STRICT enrolled FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
 SELECT least(amount,max_held_bytes),least(32,max_held_attempts) INTO STRICT held,attempts
 FROM tw_identity.storage_attempt_budget_v2 WHERE singleton FOR SHARE;
 INSERT INTO tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes,enabled,verified_at)
 VALUES(dst,org,grp,'talaworks_managed','TalaWorks Storage',amount,false,NULL);
 -- The existing binding trigger independently recomputes the hash from the registered bucket.
 INSERT INTO tw_identity.managed_destination_bindings(destination_id,provider,fingerprint)
 VALUES(dst,'b2_native_v4',fingerprint_value);
 INSERT INTO tw_identity.storage_destination_budget_v2(destination_id,max_held_attempts,max_held_bytes)
 VALUES(dst,attempts,held);
 IF NOT enrolled THEN
  INSERT INTO tw_attachment_http_private.group_setup_scope_v1 VALUES(pg_current_xact_id(),org,actor);
  UPDATE tw_identity.organization_database_quota_v1 SET policy_mode='files',enforcement_enabled=true
   WHERE org_id=org AND NOT enforcement_enabled;
  DELETE FROM tw_attachment_http_private.group_setup_scope_v1 WHERE tx=pg_current_xact_id();
 END IF;
 UPDATE tw_identity.attachment_destinations SET verified_at=clock_timestamp(),enabled=true
 WHERE id=dst AND org_id=org AND group_id=grp AND NOT enabled;
 IF NOT FOUND OR tw_identity.storage_retained_capacity_ready_v2(dst) IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'Storage unavailable' USING errcode='42501'; END IF;
END $allocate$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.allocate_paused_group_v1(uuid,uuid,uuid,bigint,text,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Browser requests never contain provider identifiers. Return only server-side routing data to a signed caller.
CREATE FUNCTION public.tw_group_storage_setup(p_body text,p_mac text) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $setup$
DECLARE actor uuid:=tw_identity.actor(); req jsonb; op text; org uuid; grp uuid; dst uuid; sub_id uuid;
 k bytea; mac bytea; supplied bytea; diff int:=0; ts bigint:=floor(extract(epoch from clock_timestamp()));
 bucket jsonb; plan jsonb; available bigint; amount bigint; fingerprint_value text; ver integer;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR actor IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated'
 OR p_body IS NULL OR octet_length(p_body)>16384 OR p_mac IS NULL OR p_mac!~'^[0-9a-f]{64}$'
 THEN RAISE EXCEPTION 'Storage denied' USING errcode='42501'; END IF;
 SELECT key_material INTO STRICT k FROM tw_attachment_http_private.user_storage_proof_key WHERE singleton;
 mac:=extensions.hmac(convert_to('group-setup-v1'||chr(10)||p_body,'UTF8'),k,'sha256');
 supplied:=decode(p_mac,'hex');
 FOR i IN 0..31 LOOP diff:=diff | (get_byte(mac,i) # get_byte(supplied,i)); END LOOP;
 IF diff<>0 THEN RAISE EXCEPTION 'Storage denied' USING errcode='42501'; END IF;
 req:=p_body::jsonb; op:=req->>'op'; org:=(req->>'org')::uuid;grp:=(req->>'grp')::uuid;
 IF req->>'session' IS NULL OR req->>'session' IS DISTINCT FROM auth.jwt()->>'session_id'
 OR (req->>'actor')::uuid IS DISTINCT FROM actor OR (req->>'expires')::bigint NOT BETWEEN ts AND ts+60
 OR op IS NULL OR op NOT IN ('discover','route','prepare','trial','activate')
 THEN RAISE EXCEPTION 'Storage denied' USING errcode='42501'; END IF;
 DELETE FROM tw_attachment_http_private.user_storage_proof_nonce WHERE expires_at<ts;
 INSERT INTO tw_attachment_http_private.user_storage_proof_nonce(nonce,expires_at) VALUES((req->>'nonce')::uuid,(req->>'expires')::bigint);
 SELECT jsonb_build_object('accountId',account_id,'bucketId',bucket_id) INTO STRICT bucket
 FROM tw_attachment_http_private.managed_bucket_v1 WHERE singleton AND bucket_name='talaworks-production';
 IF op IN ('discover','route') THEN
  -- A single verified binding bootstraps discovery. Actual routes still require a
  -- second, independently signed actor and resource scope check by the storage adapter.
  IF op='route' AND req->>'submission' IS NOT NULL THEN
   sub_id:=(req->>'submission')::uuid;
   SELECT s.org_id,s.group_id INTO org,grp FROM tw_identity.data_submissions s
    WHERE s.id=sub_id AND (s.applicant_id=actor OR (s.status='submitted' AND
       tw_identity.data_staff_role(s.org_id,s.group_id,actor) IN ('Owner','Manager','Processor','Approver','Viewer')));
  END IF;
  SELECT d.id,d.org_id,m.fingerprint INTO dst,org,fingerprint_value
   FROM tw_identity.attachment_destinations d JOIN tw_identity.managed_destination_bindings m ON m.destination_id=d.id
   JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=d.org_id AND q.enforcement_enabled AND q.policy_mode='files'
   WHERE (op='discover' OR (d.org_id=org AND d.group_id=grp)) AND d.mode='talaworks_managed'
    AND d.enabled AND d.verified_at IS NOT NULL AND m.provider='b2_native_v4'
    AND tw_identity.storage_retained_capacity_ready_v2(d.id)
    AND tw_identity.physical_binding_matches(d.id,d.mode,m.fingerprint)
   ORDER BY d.id LIMIT 1;
  IF NOT FOUND THEN RETURN '{"available":false}'; END IF;
  RETURN bucket||jsonb_build_object('available',true,'org',org,'dst',dst,'fingerprint',fingerprint_value);
 END IF;

 ver:=(req->>'revision')::integer;
 PERFORM tw_identity.group_directory_lock(org,actor);
 PERFORM 1 FROM tw_identity.groups g JOIN tw_identity.organizations o ON o.id=g.org_id
  WHERE g.org_id=org AND g.id=grp AND g.owner_id=actor AND o.owner_id=actor AND g.status='paused'
  AND g.revision=ver FOR UPDATE OF g;
 IF NOT FOUND THEN RAISE EXCEPTION 'Paused owner group required' USING errcode='42501'; END IF;
 plan:=tw_identity.attachment_plan_detail(org,grp);
 IF plan->'canEdit' IS DISTINCT FROM 'true'::jsonb OR EXISTS(SELECT FROM tw_identity.attachment_destinations d
   WHERE d.org_id=org AND d.group_id=grp AND d.mode='talaworks_managed')
 THEN RAISE EXCEPTION 'Refresh settings' USING errcode='40001'; END IF;
 SELECT tw_billing_private.paid_managed_bytes_v3(org,q.additional_gb)
  -(SELECT coalesce(sum(quota_bytes),0) FROM tw_identity.attachment_destinations WHERE org_id=org AND mode='talaworks_managed')
  -(SELECT coalesce(sum(bytes),0) FROM tw_attachment_http_private.owner_files_v1 WHERE org_id=org AND state<>'removed')
 INTO available FROM tw_identity.organization_database_quota_v1 q
 WHERE q.org_id=org AND (NOT q.enforcement_enabled OR q.policy_mode='files') FOR UPDATE;
 IF available IS NULL OR available<1000000 THEN RAISE EXCEPTION 'No capacity' USING errcode='23514'; END IF;
 IF op='prepare' THEN
  RETURN bucket||jsonb_build_object('org',org,'grp',grp,'dst',gen_random_uuid(),'availableBytes',available::text);
 END IF;
 amount:=(req->>'amount')::bigint;dst:=(req->>'dst')::uuid;fingerprint_value:=req->>'fingerprint';
 IF amount IS NULL OR amount NOT BETWEEN 1000000 AND available OR (req->>'checkedAt')::bigint NOT BETWEEN ts-60 AND ts+5
 OR req->>'checkedAt' IS NULL OR req->'confirmed' IS DISTINCT FROM 'true'::jsonb
 THEN RAISE EXCEPTION 'Storage changed' USING errcode='23514';END IF;
 IF op='trial' THEN
  -- Roll back every prospective row including the quota policy. The preflight
  -- never publishes a plan or opens intake and leaves no storage reservation.
  BEGIN
   PERFORM tw_attachment_http_private.allocate_paused_group_v1(org,grp,dst,amount,fingerprint_value,actor);
   RAISE EXCEPTION 'Rollback trial' USING errcode='PZ001';
  EXCEPTION WHEN SQLSTATE 'PZ001' THEN NULL; END;
  RETURN '{"checked":true}';
 END IF;
 PERFORM tw_attachment_http_private.allocate_paused_group_v1(org,grp,dst,amount,fingerprint_value,actor);
 RETURN tw_identity.attachment_plan_save(org,grp,ver,jsonb_build_object(
  'mode','talaworks_managed','destinationId',dst,'slots',req->'slots','confirm',true));
END $setup$;
REVOKE ALL ON FUNCTION public.tw_group_storage_setup(text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.tw_group_storage_setup(text,text) TO authenticated;
NOTIFY pgrst,'reload schema';
