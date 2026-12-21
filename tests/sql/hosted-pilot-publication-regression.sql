-- Disposable-only continuation of the metered canonical multipart test.
-- Actual applicant context, commit, publication and receipt routines.
-- Explicit fixture-only binding projection is NOT physical provider proof.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR (SELECT count(*) FROM tw_identity.storage_attempts_v2)<>3
 OR to_regnamespace('pilot_publication_fixture') IS NOT NULL
 THEN RAISE EXCEPTION 'Expected isolated multipart checkpoint'; END IF;
END $guard$;
CREATE SCHEMA pilot_publication_fixture;
REVOKE ALL ON SCHEMA pilot_publication_fixture FROM PUBLIC,anon,authenticated;
CREATE TABLE pilot_publication_fixture.binding(destination_id uuid PRIMARY KEY,mode text NOT NULL,fingerprint text NOT NULL,configured boolean NOT NULL);
-- These two functions deliberately model only a verified binding read
-- from a private synthetic record. They are not the hosted implementations.
CREATE FUNCTION tw_identity.physical_binding_matches(p_destination uuid,p_mode text,p_fingerprint text)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $binding$
 SELECT EXISTS(SELECT 1 FROM pilot_publication_fixture.binding b WHERE b.destination_id=p_destination AND b.mode=p_mode AND b.fingerprint=p_fingerprint)
$binding$;
CREATE FUNCTION tw_identity.runtime_destination_configured(p_destination uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $configured$
 SELECT EXISTS(SELECT 1 FROM pilot_publication_fixture.binding b WHERE b.destination_id=p_destination AND b.configured)
$configured$;
REVOKE ALL ON FUNCTION tw_identity.physical_binding_matches(uuid,text,text),tw_identity.runtime_destination_configured(uuid) FROM PUBLIC,anon,authenticated;
-- Minimal fixture rule columns; the actual context still compares the
-- current plan/rule/actor, destination, size, expiry and draft revision.
ALTER TABLE tw_identity.attachment_rule_versions ADD COLUMN group_id uuid,ADD COLUMN rule_version integer,ADD COLUMN destination_id uuid,ADD COLUMN mode text,ADD COLUMN slots jsonb;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS attachment_planning_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS attachment_reservations_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS attachment_transfers_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS attachment_cleanup_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS multipart_sessions_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS multipart_cleanup_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS multipart_commit_enabled boolean NOT NULL DEFAULT false;
UPDATE tw_identity.data_intake_gate SET attachment_planning_enabled=true,attachment_reservations_enabled=true,attachment_transfers_enabled=true,attachment_cleanup_enabled=true,multipart_sessions_enabled=true,multipart_cleanup_enabled=true,multipart_commit_enabled=true WHERE singleton;
\i :publication_functions
REVOKE ALL ON FUNCTION tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text),tw_identity.storage_multipart_live_v2(uuid,uuid,uuid),tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.record_attachment_stored(uuid,uuid,uuid,text),tw_identity.require_attachment_planning(),tw_identity.require_multipart_ledger() FROM PUBLIC,anon,authenticated;
DO $publication$
DECLARE a tw_identity.storage_attempts_v2%rowtype; s tw_identity.data_submissions%rowtype;
 org uuid; invoice uuid; receipt jsonb; replay jsonb; oid uuid; old_used bigint; old_reserved bigint; old_hold bigint;
 old_other_hold bigint; other_attempt uuid; slots jsonb; claim text;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE transfer_kind='multipart' AND phase='stored' AND published_at IS NULL;
 SELECT * INTO STRICT s FROM tw_identity.data_submissions WHERE id=a.submission_id;
 org:=s.org_id;
 SELECT invoice_id INTO STRICT invoice FROM tw_billing_private.organization_entitlement WHERE org_id=org;
 SELECT attempt_id INTO STRICT other_attempt FROM tw_identity.storage_attempts_v2 WHERE transfer_kind='multipart' AND phase='uncertain';
 SELECT remaining_bytes INTO STRICT old_other_hold FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=other_attempt;
 SELECT remaining_bytes INTO STRICT old_hold FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id;
 INSERT INTO pilot_publication_fixture.binding VALUES(a.destination_id,a.mode,a.fingerprint,true);
 slots:=jsonb_build_array(jsonb_build_object('id',a.slot_id));
 INSERT INTO tw_identity.attachment_rule_versions(org_id,group_id,rule_version,destination_id,mode,slots) VALUES(org,s.group_id,s.rule_version,a.destination_id,a.mode,slots);
 INSERT INTO tw_identity.group_attachment_plans(org_id,group_id,mode,destination_id,slots) VALUES(org,s.group_id,a.mode,a.destination_id,slots);
 UPDATE tw_identity.attachment_destinations SET verified_at=clock_timestamp() WHERE id=a.destination_id;
 UPDATE tw_identity.attachment_reservations SET group_id=s.group_id,submission_id=s.id,applicant_id=a.actor_id,object_id=a.object_id,slot_id=a.slot_id,rule_version=s.rule_version,expected_bytes=a.expected_bytes,expected_sha256=a.expected_sha256,expected_mime=a.expected_mime,expires_at=a.expires_at WHERE id=a.applicant_reservation_id;
 -- Create the previously absent legacy transfer row without claiming
 -- real provider work; record the stored evidence using actual routine.
 INSERT INTO tw_identity.attachment_transfer_attempts(reservation_id,attempt_id,draft_revision) VALUES(a.applicant_reservation_id,a.attempt_id,a.draft_revision);
 PERFORM tw_identity.record_attachment_stored(a.applicant_reservation_id,a.attempt_id,a.object_id,a.generation);
 claim:=jsonb_build_object('sub',a.actor_id,'session_id',a.session_id)::text;
 PERFORM set_config('request.jwt.claims',claim,true);
 PERFORM set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId',a.destination_id,'mode',a.mode,'fingerprint',a.fingerprint))::text,true);
 -- A normal authenticated caller cannot invoke private publication.
 EXECUTE 'SET LOCAL ROLE authenticated';
 BEGIN
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'public execution of private publication accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 EXECUTE 'RESET ROLE';
 -- Trusted fixture calls internal routines with the exact current applicant
 -- claim. Signed machine wrapper authorization is not exercised here.
 IF tw_identity.storage_receipt_v2(a.actor_id,a.session_id,a.submission_id,NULL,a.applicant_reservation_id,a.draft_revision,a.draft_revision,'multipart',a.attempt_id,NULL,NULL) IS NOT NULL THEN RAISE EXCEPTION 'unpublished attempt returned receipt'; END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT old_used,old_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 BEGIN
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,gen_random_uuid(),a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'foreign session published';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Publication unavailable' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes-1,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'wrong bytes published';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Publication unavailable' THEN RAISE; END IF;
 END;
 UPDATE pilot_publication_fixture.binding SET configured=false WHERE destination_id=a.destination_id;
 BEGIN
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'unconfigured destination published';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Publication unavailable' THEN RAISE; END IF;
 END;
 UPDATE pilot_publication_fixture.binding SET configured=true WHERE destination_id=a.destination_id;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=old_used AND reserved_bytes=old_reserved)
 OR EXISTS(SELECT 1 FROM tw_identity.committed_attachments WHERE reservation_id=a.applicant_reservation_id) THEN RAISE EXCEPTION 'denied publication mutated receipt or meter'; END IF;
 -- A revision conflict after the transfer has been stored must not publish.
 BEGIN
  UPDATE tw_identity.data_submissions SET revision=revision+1 WHERE id=s.id;
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'stale draft revision published';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Revision conflict' THEN RAISE; END IF;
 END;
 -- Already admitted work can publish after paid term expiry; actual
 -- reservation expiry is a separate condition and remains enforced.
 UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()-interval '1 minute' WHERE invoice_id=invoice;
 receipt:=tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
 oid:=(receipt->>'attachmentId')::uuid;
 IF receipt IS DISTINCT FROM jsonb_build_object('attachmentId',oid,'submissionId',s.id,'slotId',a.slot_id,'revision',a.draft_revision+1,'bytes',a.expected_bytes,'mime',a.expected_mime)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE attempt_id=a.attempt_id AND published_at IS NOT NULL AND publication_receipt=receipt)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.committed_attachments c JOIN tw_identity.attachment_transfer_attempts t USING(reservation_id) WHERE c.id=oid AND t.attempt_id=a.attempt_id AND t.state='committed' AND c.committed_at=t.committed_at)
 OR (SELECT revision FROM tw_identity.data_submissions WHERE id=s.id) IS DISTINCT FROM a.draft_revision+1
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id) IS DISTINCT FROM 0::bigint
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=other_attempt) IS DISTINCT FROM old_other_hold
 OR (SELECT released_at FROM tw_identity.attachment_reservations WHERE id=a.applicant_reservation_id) IS NOT NULL
 THEN RAISE EXCEPTION 'publication atomic receipt or completion reserve mismatch'; END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT old_used,old_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 replay:=tw_identity.storage_receipt_v2(a.actor_id,a.session_id,s.id,NULL,a.applicant_reservation_id,a.draft_revision,a.draft_revision,'multipart',a.attempt_id,NULL,NULL);
 IF replay IS DISTINCT FROM receipt THEN RAISE EXCEPTION 'receipt replay mismatch'; END IF;
 BEGIN
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'duplicate publication accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Publication unavailable' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.storage_receipt_v2(a.actor_id,a.session_id,s.id,NULL,a.applicant_reservation_id,a.draft_revision,a.draft_revision,'multipart',gen_random_uuid(),NULL,NULL);
  RAISE EXCEPTION 'wrong attempt receipt returned';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=old_used AND reserved_bytes=old_reserved)
 OR (SELECT count(*) FROM tw_identity.committed_attachments WHERE reservation_id=a.applicant_reservation_id)<>1 THEN RAISE EXCEPTION 'receipt lookup or replay charged twice'; END IF;
 -- Fixture rule/plan rows are intentionally not metered by this subset.
 PERFORM pg_temp.assert_storage_meter(org);
 RAISE NOTICE 'PASS actual canonical multipart publication, exact redacted receipt, stale/session/binding denials, expiry completion and replay accounting';
END $publication$;
