-- Disposable continuation: actual staff output scope, publication and receipt.
-- Synthetic destination/machine preflight and pre-admitted reservation only.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='tw_attachment_http_transfer')
 OR EXISTS(SELECT 1 FROM tw_identity.approval_output_drafts)
 OR EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations)
 OR EXISTS(SELECT 1 FROM tw_identity.approval_output_rule_versions)
 OR (SELECT count(*) FROM tw_identity.storage_recovery_jobs_v2 WHERE completed_at IS NOT NULL)<>1
 THEN RAISE EXCEPTION 'Expected private staff-output checkpoint'; END IF;
END $guard$;
-- Expand empty fixture dependencies; the canonical ledger FKs stay intact.
ALTER TABLE tw_identity.approval_output_rule_versions ADD COLUMN group_id uuid NOT NULL, ADD COLUMN rule_version integer NOT NULL, ADD COLUMN destination_id uuid, ADD COLUMN slots jsonb NOT NULL DEFAULT '[]', ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(), ADD PRIMARY KEY(group_id,rule_version);
ALTER TABLE tw_identity.approval_output_drafts ALTER COLUMN id SET DEFAULT gen_random_uuid(), ADD COLUMN author_id uuid NOT NULL REFERENCES tw_identity.principals(id), ADD COLUMN case_revision integer NOT NULL CHECK(case_revision>0), ADD COLUMN revision integer NOT NULL DEFAULT 1 CHECK(revision>0), ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(), ADD UNIQUE(submission_id), ADD FOREIGN KEY(submission_id) REFERENCES tw_identity.data_submissions(id);
ALTER TABLE tw_identity.approval_output_reservations
 ADD COLUMN draft_id uuid NOT NULL REFERENCES tw_identity.approval_output_drafts(id),
 ADD COLUMN destination_id uuid NOT NULL REFERENCES tw_identity.attachment_destinations(id),
 ADD COLUMN slot_id uuid NOT NULL, ADD COLUMN request_key uuid NOT NULL,
 ADD COLUMN object_id uuid NOT NULL UNIQUE, ADD COLUMN expected_bytes bigint NOT NULL CHECK(expected_bytes BETWEEN 1 AND 10485760),
 ADD COLUMN expected_mime text NOT NULL, ADD COLUMN expected_sha256 text NOT NULL CHECK(expected_sha256~'^[a-f0-9]{64}$'),
 ADD COLUMN expires_at timestamptz NOT NULL, ADD COLUMN attempt_id uuid UNIQUE, ADD COLUMN claim_revision integer,
 ADD COLUMN generation text CHECK(length(generation) BETWEEN 1 AND 512 AND generation !~ '[^A-Za-z0-9._-]'),
 ADD COLUMN committed_at timestamptz, ADD COLUMN attachment_id uuid UNIQUE,
 ADD COLUMN released_at timestamptz, ADD COLUMN cleanup_key uuid, ADD COLUMN cleanup_requested_at timestamptz,
 ADD UNIQUE(draft_id,request_key),
 ADD CHECK((attempt_id IS NULL AND claim_revision IS NULL AND generation IS NULL AND committed_at IS NULL AND attachment_id IS NULL)
 OR (attempt_id IS NOT NULL AND claim_revision IS NOT NULL AND ((committed_at IS NULL AND attachment_id IS NULL) OR (committed_at IS NOT NULL AND attachment_id IS NOT NULL AND generation IS NOT NULL))));
DO $meter$
DECLARE tbl text;
BEGIN
 FOREACH tbl IN ARRAY ARRAY['approval_output_rule_versions','approval_output_drafts','approval_output_reservations'] LOOP
  EXECUTE format('ALTER TABLE tw_identity.%I ENABLE ROW LEVEL SECURITY',tbl);
  EXECUTE format('REVOKE ALL ON TABLE tw_identity.%I FROM PUBLIC,anon,authenticated',tbl);
  EXECUTE format('CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.%I FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1()',tbl);
 END LOOP;
END $meter$;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS approval_output_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS staff_output_pages_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS staff_output_transfers_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS staff_output_cleanup_worker_enabled boolean NOT NULL DEFAULT false;
UPDATE tw_identity.data_intake_gate SET approval_output_enabled=true,staff_output_pages_enabled=true,staff_output_transfers_enabled=true,staff_output_cleanup_worker_enabled=true WHERE singleton;
-- Only this private test binding stands in for verified physical configuration.
CREATE FUNCTION tw_identity.configured_destination_accepts_new_files(p_destination uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $binding$
 SELECT EXISTS(SELECT 1 FROM pilot_publication_fixture.binding b JOIN tw_identity.attachment_destinations d ON d.id=b.destination_id WHERE b.destination_id=p_destination AND b.configured AND d.enabled AND d.verified_at IS NOT NULL)
$binding$;
CREATE FUNCTION tw_identity.attachment_runtime_preflight(p_destinations uuid[]) RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $preflight$
 SELECT cardinality(p_destinations)=1 AND tw_identity.configured_destination_accepts_new_files(p_destinations[1])
$preflight$;
-- Retained-mode admission is not exercised here and remains denied.
CREATE FUNCTION tw_identity.storage_retained_capacity_ready_v2(p_destination uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $retained$ SELECT false $retained$;
\i :staff_output_functions
REVOKE ALL ON FUNCTION tw_identity.configured_destination_accepts_new_files(uuid),tw_identity.attachment_runtime_preflight(uuid[]),tw_identity.storage_retained_capacity_ready_v2(uuid),tw_identity.destination_charged_bytes(uuid),tw_identity.output_case_context(uuid,integer),tw_identity.create_output_draft(uuid,integer),tw_identity.output_draft_context(uuid,integer),tw_identity.output_transfer_context(uuid,uuid,integer),tw_identity.record_output_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_output(uuid,uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.require_output_draft_scope(uuid,uuid),tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.require_staff_output_runtime(),tw_identity.require_staff_output_transfer() FROM PUBLIC,anon,authenticated;
DO $prepare$
DECLARE j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype; dest tw_identity.attachment_destinations%rowtype;
 org uuid; grp uuid; inv uuid; sub uuid; rev int; od uuid; res uuid:=gen_random_uuid(); aid uuid:=gen_random_uuid(); obj uuid:=gen_random_uuid(); slot uuid:=gen_random_uuid();
 response jsonb; op uuid; action_name text; part_no int; part_size bigint; h1 text; h2 text; i int; expiry timestamptz:=clock_timestamp()+interval '1 hour';
 owner_claim text; applicant_claim text; provider text:=repeat('s',512);
 output_applicant uuid:='49800000-0000-4000-8000-000000000004';
 original_draft jsonb;
BEGIN
 SELECT * INTO STRICT j FROM tw_identity.storage_recovery_jobs_v2;
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id;
 SELECT * INTO STRICT dest FROM tw_identity.attachment_destinations WHERE id=a.destination_id;
 org:=dest.org_id;grp:=dest.group_id;
 SELECT invoice_id INTO STRICT inv FROM tw_billing_private.organization_entitlement WHERE org_id=org;
 UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()+interval '1 hour' WHERE invoice_id=inv;
 owner_claim:=jsonb_build_object('sub',j.operator_id,'session_id',j.operator_session)::text;
 -- Never submit, discard or reclassify the unresolved recovery case.
 SELECT to_jsonb(d) INTO STRICT original_draft FROM tw_identity.data_submissions d WHERE id=a.submission_id AND status='draft';
 IF EXISTS(SELECT 1 FROM tw_identity.data_submissions d WHERE d.org_id=org AND d.group_id=grp AND d.applicant_id=output_applicant AND d.status='draft')
 OR a.actor_id=output_applicant OR j.operator_id=output_applicant THEN RAISE EXCEPTION 'Expected independent output applicant'; END IF;
 applicant_claim:=jsonb_build_object('sub',output_applicant,'session_id','49900000-0000-4000-8000-000000000004')::text;
 EXECUTE 'SET LOCAL ROLE authenticated';
 -- Preserve an explicit regression for the one-open-draft invariant.
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a.actor_id,'session_id',a.session_id)::text,true);
 BEGIN
  PERFORM public.tw_d1_create_draft(org,grp,1,gen_random_uuid());
  RAISE EXCEPTION 'second recovery draft accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Existing draft' THEN RAISE; END IF;
 END;
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 response:=public.tw_d1_create_draft(org,grp,1,gen_random_uuid());sub:=(response->>'submissionId')::uuid;
 response:=public.tw_d1_draft_command(sub,(response->>'revision')::int,'save',jsonb_build_object('49a00000-0000-4000-8000-000000000003','Staff output reference'));
 response:=public.tw_d1_draft_command(sub,(response->>'revision')::int,'submit',NULL);rev:=(response->>'revision')::int;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 response:=public.tw_d1_staff_command(org,grp,sub,rev,'start_review','');rev:=(response->'submission'->>'revision')::int;
 EXECUTE 'RESET ROLE';
 IF sub=a.submission_id
 OR (SELECT to_jsonb(d) FROM tw_identity.data_submissions d WHERE id=a.submission_id) IS DISTINCT FROM original_draft
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_submissions d JOIN tw_identity.data_case_workflow w ON w.submission_id=d.id WHERE d.id=sub AND d.applicant_id=output_applicant AND d.status='submitted' AND w.state='in_review')
 THEN RAISE EXCEPTION 'Independent staff-output case setup failed'; END IF;
 INSERT INTO tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,policy,destination_id,slots)
 VALUES(org,grp,1,'optional_files',dest.id,jsonb_build_array(jsonb_build_object('slotId',slot,'label','Output','required',false,'minFiles',0,'maxFiles',2,'maxBytes',10485760,'allowedMimeTypes',jsonb_build_array('application/pdf'))));
 response:=tw_identity.create_output_draft(sub,rev);od:=(response->>'draftId')::uuid;
 IF (response->>'revision')::int IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'output draft revision mismatch';END IF;
 -- Pre-admitted output reservation/claim is synthetic. Actual canonical spend,
 -- observation, output stored recording and publication follow.
 INSERT INTO tw_identity.approval_output_reservations(id,draft_id,destination_id,slot_id,request_key,object_id,expected_bytes,expected_mime,expected_sha256,expires_at,attempt_id,claim_revision)
 VALUES(res,od,dest.id,slot,gen_random_uuid(),obj,10000000,'application/pdf',repeat('b',64),expiry,aid,1);
 INSERT INTO tw_identity.storage_attempts_v2(attempt_id,output_reservation_id,output_draft_id,submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,case_revision,expected_bytes,expected_sha256,expected_mime,transfer_kind,part_bytes,part_count,expires_at)
 VALUES(aid,res,od,sub,j.operator_id,j.operator_session,dest.id,a.fingerprint,dest.mode,obj,slot,1,rev,10000000,repeat('b',64),'application/pdf','multipart',5000000,2,expiry);
 FOR i IN 1..4 LOOP
  op:=gen_random_uuid();action_name:=CASE WHEN i=1 THEN 'start' WHEN i=4 THEN 'finish' ELSE 'part' END;
  part_no:=CASE WHEN action_name='part' THEN i-1 END;part_size:=CASE WHEN part_no IS NOT NULL THEN 5000000 END;
  h1:=CASE WHEN part_no IS NOT NULL THEN repeat('a',40) END;h2:=CASE WHEN part_no IS NOT NULL THEN repeat('b',64) END;
  -- Execute mutations in separate statements; SQL boolean evaluation order
  -- is not an ordering contract for spend followed by observation.
  IF tw_identity.storage_spend_v2(aid,op,i,action_name,repeat('d',64),part_no,part_size,h1,h2) IS DISTINCT FROM true THEN RAISE EXCEPTION 'output spend failed';END IF;
  IF tw_identity.storage_observe_v2(aid,op,repeat('d',64),repeat('e',64),provider) IS DISTINCT FROM true THEN RAISE EXCEPTION 'output observation failed';END IF;
 END LOOP;
 PERFORM tw_identity.record_output_stored(res,aid,obj,provider);
 PERFORM pg_temp.assert_storage_meter(org);
 PERFORM set_config('pilot.staff_output_attempt',aid::text,true);
 PERFORM set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId',dest.id,'mode',dest.mode,'fingerprint',a.fingerprint))::text,true);
 PERFORM set_config('request.jwt.claims',owner_claim,true);
END $prepare$;
-- The exact hosted runtime guard checks session_user and role. The fixture
-- bridge is deliberately privileged for the internal function subset only,
-- not the actual machine-token wrapper or production ACL installation.
CREATE ROLE tw_attachment_http_transfer NOLOGIN NOINHERIT NOBYPASSRLS;
GRANT tw_attachment_http_transfer TO authenticator;
CREATE FUNCTION pilot_publication_fixture.exercise_staff_output() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $exercise$
DECLARE a tw_identity.storage_attempts_v2%rowtype; res tw_identity.approval_output_reservations%rowtype; sub tw_identity.data_submissions%rowtype;
 org uuid; inv uuid; receipt jsonb; replay jsonb; oid uuid; used_before bigint; reserved_before bigint; held_before bigint; charged_before numeric; other_hold bigint; other_attempt uuid;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=current_setting('pilot.staff_output_attempt')::uuid;
 SELECT * INTO STRICT res FROM tw_identity.approval_output_reservations WHERE id=a.output_reservation_id;
 SELECT * INTO STRICT sub FROM tw_identity.data_submissions WHERE id=a.submission_id;
 org:=sub.org_id;
 SELECT invoice_id INTO STRICT inv FROM tw_billing_private.organization_entitlement WHERE org_id=org;
 SELECT attempt_id INTO STRICT other_attempt FROM tw_identity.storage_recovery_jobs_v2;
 SELECT remaining_bytes INTO STRICT other_hold FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=other_attempt;
 SELECT remaining_bytes INTO STRICT held_before FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id;
 IF held_before<=0 THEN RAISE EXCEPTION 'prepublication hold missing';END IF;
 charged_before:=tw_identity.destination_charged_bytes(a.destination_id);
 IF tw_identity.storage_receipt_v2(a.actor_id,a.session_id,a.submission_id,a.output_draft_id,res.id,a.case_revision,a.draft_revision,'multipart',a.attempt_id,NULL,NULL) IS NOT NULL THEN RAISE EXCEPTION 'unpublished output receipt returned';END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT used_before,reserved_before FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 BEGIN
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,gen_random_uuid(),a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'wrong output session published';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Publication unavailable' THEN RAISE;END IF;
 END;
 BEGIN
  UPDATE tw_identity.approval_output_drafts SET revision=revision+1 WHERE id=a.output_draft_id;
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'stale output revision published';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Output revision conflict' THEN RAISE;END IF;
 END;
 BEGIN
  UPDATE tw_identity.data_submissions SET revision=revision+1 WHERE id=a.submission_id;
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'stale case revision published';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Case revision conflict' THEN RAISE;END IF;
 END;
 BEGIN
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes-1,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'wrong output bytes published';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Publication unavailable' THEN RAISE;END IF;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=used_before AND reserved_bytes=reserved_before) OR EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations WHERE id=res.id AND committed_at IS NOT NULL) THEN RAISE EXCEPTION 'denied output mutated state';END IF;
 UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()-interval '1 minute' WHERE invoice_id=inv;
 receipt:=tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
 oid:=(receipt->>'attachmentId')::uuid;
 IF receipt IS DISTINCT FROM jsonb_build_object('attachmentId',oid,'submissionId',a.submission_id,'draftId',a.output_draft_id,'slotId',a.slot_id,'revision',2,'bytes',a.expected_bytes,'mime',a.expected_mime)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE attempt_id=a.attempt_id AND published_at IS NOT NULL AND publication_receipt=receipt)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations WHERE id=res.id AND attachment_id=oid AND committed_at IS NOT NULL AND released_at IS NULL)
 OR (SELECT revision FROM tw_identity.approval_output_drafts WHERE id=a.output_draft_id) IS DISTINCT FROM 2
 OR (SELECT revision FROM tw_identity.data_submissions WHERE id=a.submission_id) IS DISTINCT FROM a.case_revision
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id) IS DISTINCT FROM 0::bigint
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=other_attempt) IS DISTINCT FROM other_hold
 OR tw_identity.destination_charged_bytes(a.destination_id) IS DISTINCT FROM charged_before THEN RAISE EXCEPTION 'output receipt or hold mismatch';END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT used_before,reserved_before FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 replay:=tw_identity.storage_receipt_v2(a.actor_id,a.session_id,a.submission_id,a.output_draft_id,res.id,a.case_revision,a.draft_revision,'multipart',a.attempt_id,NULL,NULL);
 IF replay IS DISTINCT FROM receipt THEN RAISE EXCEPTION 'output receipt replay mismatch';END IF;
 BEGIN
  PERFORM tw_identity.storage_publish_multipart_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'duplicate output publication accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Publication unavailable' THEN RAISE;END IF;
 END;
 BEGIN
  PERFORM tw_identity.storage_receipt_v2(a.actor_id,a.session_id,a.submission_id,gen_random_uuid(),res.id,a.case_revision,a.draft_revision,'multipart',a.attempt_id,NULL,NULL);
  RAISE EXCEPTION 'foreign output draft receipt accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Receipt scope denied' THEN RAISE;END IF;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=used_before AND reserved_bytes=reserved_before) THEN RAISE EXCEPTION 'output replay changed accounting';END IF;
 PERFORM pg_temp.assert_storage_meter(org);
 RAISE NOTICE 'PASS actual canonical staff-output publication, scoped receipt, independent reserves and retained destination charge';
END $exercise$;
REVOKE ALL ON FUNCTION pilot_publication_fixture.exercise_staff_output() FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA pilot_publication_fixture TO tw_attachment_http_transfer;
GRANT EXECUTE ON FUNCTION pilot_publication_fixture.exercise_staff_output() TO tw_attachment_http_transfer;
SET LOCAL SESSION AUTHORIZATION authenticator;
SET LOCAL ROLE authenticated;
DO $denial$
BEGIN
 BEGIN
  PERFORM pilot_publication_fixture.exercise_staff_output();
  RAISE EXCEPTION 'client accessed staff publication fixture';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $denial$;
RESET ROLE;
SET LOCAL ROLE tw_attachment_http_transfer;
SELECT pilot_publication_fixture.exercise_staff_output();
RESET ROLE;
RESET SESSION AUTHORIZATION;
REVOKE EXECUTE ON FUNCTION pilot_publication_fixture.exercise_staff_output() FROM tw_attachment_http_transfer;
