-- Disposable-only continuation after the storage accounting checkpoint.
-- Legacy evidence routines are exercised in a savepoint, not reactivated
-- as a product route. No provider transport or authorization is simulated
-- as real. Canonical spend/observe below uses the actual internal routines.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR to_regclass('tw_identity.multipart_upload_sessions') IS NOT NULL
 OR (SELECT count(*) FROM tw_identity.storage_attempts_v2)<>2
 THEN RAISE EXCEPTION 'Expected isolated storage accounting checkpoint'; END IF;
END $guard$;
SAVEPOINT multipart_compatibility;
create table tw_identity.multipart_upload_sessions(
 id uuid primary key default gen_random_uuid(),
 applicant_reservation_id uuid unique references tw_identity.attachment_reservations(id),
 output_reservation_id uuid unique references tw_identity.approval_output_reservations(id),
 output_draft_id uuid references tw_identity.approval_output_drafts(id),
 submission_id uuid not null references tw_identity.data_submissions(id),
 actor_id uuid not null references tw_identity.principals(id),
 destination_id uuid not null references tw_identity.attachment_destinations(id),
 binding_mode text not null check(binding_mode in ('talaworks_managed','byos')),
 binding_fingerprint text not null check(binding_fingerprint ~ '^[a-f0-9]{64}$'),
 object_id uuid not null unique,transfer_attempt_id uuid not null unique,
 case_revision integer not null check(case_revision>0),draft_revision integer not null check(draft_revision>0),
 expected_bytes bigint not null check(expected_bytes between 5000001 and 10000000000000),
 expected_sha256 text not null check(expected_sha256 ~ '^[a-f0-9]{64}$'),
 expected_mime text not null check(expected_mime in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain')),
 part_bytes bigint not null check(part_bytes between 5000000 and 5000000000),
 part_count integer not null check(part_count between 2 and 10000),
 confirmed_parts integer not null default 0 check(confirmed_parts>=0),
 state text not null default 'start_pending' check(state in ('start_pending','uploading','finalize_pending')),
 provider_file_id text check(char_length(provider_file_id) between 1 and 512 and provider_file_id ~ '^[A-Za-z0-9._-]+$'),
 created_at timestamptz not null default clock_timestamp(),expires_at timestamptz not null,
 unique(destination_id,provider_file_id),
 check((applicant_reservation_id is not null and output_reservation_id is null and output_draft_id is null and case_revision=draft_revision) or
       (applicant_reservation_id is null and output_reservation_id is not null and output_draft_id is not null)),
 check(part_count=(expected_bytes+part_bytes-1)/part_bytes),
 check(confirmed_parts<=part_count),
 check((state='start_pending' and provider_file_id is null and confirmed_parts=0) or
       (state='uploading' and provider_file_id is not null) or
       (state='finalize_pending' and provider_file_id is not null and confirmed_parts=part_count))
);
create table tw_identity.multipart_upload_parts(
 session_id uuid not null references tw_identity.multipart_upload_sessions(id),
 part_number integer not null check(part_number between 1 and 10000),
 part_attempt_id uuid not null unique default gen_random_uuid(),
 byte_offset bigint not null check(byte_offset>=0),byte_length bigint not null check(byte_length between 1 and 5000000000),
 sha1 text not null check(sha1 ~ '^[a-f0-9]{40}$'),sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'),
 claimed_at timestamptz not null default clock_timestamp(),confirmed_at timestamptz,
 primary key(session_id,part_number)
);
CREATE UNIQUE INDEX multipart_one_pending_part ON tw_identity.multipart_upload_parts(session_id) WHERE confirmed_at IS NULL;
-- Install observed old constraints on an empty table, then use the exact
-- two replacement statements from the prepared corrective SQL candidate.
ALTER TABLE tw_identity.multipart_upload_sessions DROP CONSTRAINT multipart_upload_sessions_provider_file_id_check,
 ADD CONSTRAINT multipart_upload_sessions_provider_file_id_check CHECK(provider_file_id ~ '^[A-Za-z0-9._-]{1,512}$');
ALTER TABLE tw_identity.multipart_upload_sessions ADD COLUMN finished_generation text,
 ADD CONSTRAINT multipart_finished_generation CHECK(finished_generation IS NULL OR (state='finalize_pending' AND finished_generation=provider_file_id AND finished_generation ~ '^[A-Za-z0-9._-]{1,512}$'));
ALTER TABLE tw_identity.multipart_upload_sessions DROP CONSTRAINT multipart_finished_generation, ADD CONSTRAINT multipart_finished_generation CHECK (((finished_generation IS NULL) OR ((state = 'finalize_pending'::text) AND (finished_generation = provider_file_id) AND ((length(finished_generation) BETWEEN 1 AND 512 AND finished_generation !~ '[^A-Za-z0-9._-]')))));
ALTER TABLE tw_identity.multipart_upload_sessions DROP CONSTRAINT multipart_upload_sessions_provider_file_id_check, ADD CONSTRAINT multipart_upload_sessions_provider_file_id_check CHECK (((length(provider_file_id) BETWEEN 1 AND 512 AND provider_file_id !~ '[^A-Za-z0-9._-]')));
ALTER TABLE tw_identity.multipart_upload_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_identity.multipart_upload_parts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_identity.multipart_upload_sessions,tw_identity.multipart_upload_parts FROM PUBLIC,anon,authenticated;
\i :multipart_functions
REVOKE ALL ON FUNCTION tw_identity.multipart_record_started(uuid,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),tw_identity.multipart_progress(tw_identity.multipart_upload_sessions),tw_identity.multipart_confirm_part(uuid,uuid,text,integer,bigint,text) FROM PUBLIC,anon,authenticated;
DO $legacy$
DECLARE a tw_identity.storage_attempts_v2%rowtype; sid uuid:=gen_random_uuid(); r jsonb; bad text; part_id uuid; i int; provider text:=repeat('p',512);
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE transfer_kind='multipart';
 INSERT INTO tw_identity.multipart_upload_sessions(id,applicant_reservation_id,submission_id,actor_id,destination_id,binding_mode,binding_fingerprint,object_id,transfer_attempt_id,case_revision,draft_revision,expected_bytes,expected_sha256,expected_mime,part_bytes,part_count,expires_at)
 VALUES(sid,a.applicant_reservation_id,a.submission_id,a.actor_id,a.destination_id,a.mode,a.fingerprint,a.object_id,a.attempt_id,a.draft_revision,a.draft_revision,a.expected_bytes,a.expected_sha256,a.expected_mime,a.part_bytes,a.part_count,a.expires_at);
 FOREACH bad IN ARRAY ARRAY[NULL::text,'',repeat('x',513),'bad/value',E'a\nb','é'] LOOP
  BEGIN
   PERFORM tw_identity.multipart_record_started(sid,bad);
   RAISE EXCEPTION 'invalid start identifier accepted';
  EXCEPTION WHEN invalid_parameter_value THEN
   IF SQLERRM<>'Invalid provider evidence' THEN RAISE; END IF;
  END;
  BEGIN
   PERFORM tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'start',bad,NULL,NULL,NULL,NULL,NULL);
   RAISE EXCEPTION 'invalid multipart evidence accepted';
  EXCEPTION WHEN insufficient_privilege THEN
   IF SQLERRM<>'Multipart evidence mismatch' THEN RAISE; END IF;
  END;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions WHERE id=sid AND state='start_pending' AND provider_file_id IS NULL) THEN RAISE EXCEPTION 'rejected start mutated session'; END IF;
 r:=tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'start',provider,NULL,NULL,NULL,NULL,NULL);
 IF r->>'state' IS DISTINCT FROM 'uploading' OR r ? 'providerId' OR r ? 'providerFileId' THEN RAISE EXCEPTION 'multipart start projection mismatch'; END IF;
 IF tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'start',provider,NULL,NULL,NULL,NULL,NULL) IS DISTINCT FROM r THEN RAISE EXCEPTION 'start replay changed progress'; END IF;
 BEGIN
  PERFORM tw_identity.multipart_record_started(sid,'different-provider');
  RAISE EXCEPTION 'provider replacement accepted';
 EXCEPTION WHEN serialization_failure THEN NULL;
 END;
 FOR i IN 1..2 LOOP
  part_id:=gen_random_uuid();
  INSERT INTO tw_identity.multipart_upload_parts(session_id,part_number,part_attempt_id,byte_offset,byte_length,sha1,sha256)
  VALUES(sid,i,part_id,(i-1)*a.part_bytes,a.part_bytes,repeat('a',40),repeat('b',64));
  BEGIN
   PERFORM tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'part',provider,part_id,i,a.part_bytes,repeat('a',40),repeat('c',64));
   RAISE EXCEPTION 'wrong part hash accepted';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  r:=tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'part',provider,part_id,i,a.part_bytes,repeat('a',40),repeat('b',64));
  IF (r->>'confirmedParts')::int IS DISTINCT FROM i THEN RAISE EXCEPTION 'wrong confirmed part count'; END IF;
  IF tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'part',provider,part_id,i,a.part_bytes,repeat('a',40),repeat('b',64)) IS DISTINCT FROM r THEN RAISE EXCEPTION 'part replay changed progress'; END IF;
 END LOOP;
 -- Fixture-only transition: finish authorization/context is not executed.
 UPDATE tw_identity.multipart_upload_sessions SET state='finalize_pending' WHERE id=sid;
 BEGIN
  PERFORM tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'finish',provider,NULL,NULL,a.expected_bytes-1,NULL,a.expected_sha256);
  RAISE EXCEPTION 'wrong finish bytes accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 r:=tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'finish',provider,NULL,NULL,a.expected_bytes,NULL,a.expected_sha256);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions WHERE id=sid AND finished_generation=provider AND provider_file_id=provider AND confirmed_parts=2) THEN RAISE EXCEPTION 'valid 512-character finish evidence not stored'; END IF;
 IF tw_identity.multipart_record_evidence(sid,a.attempt_id,a.object_id,a.destination_id,a.fingerprint,a.mode,'finish',provider,NULL,NULL,a.expected_bytes,NULL,a.expected_sha256) IS DISTINCT FROM r THEN RAISE EXCEPTION 'finish replay changed progress'; END IF;
 BEGIN
  UPDATE tw_identity.multipart_upload_sessions SET finished_generation='different' WHERE id=sid;
  RAISE EXCEPTION 'inconsistent finish constraint accepted';
 EXCEPTION WHEN check_violation THEN NULL;
 END;
 BEGIN
  UPDATE tw_identity.multipart_upload_sessions SET provider_file_id=repeat('a',513),finished_generation=repeat('a',513) WHERE id=sid;
  RAISE EXCEPTION 'overlong direct ledger value accepted';
 EXCEPTION WHEN check_violation THEN NULL;
 END;
 RAISE NOTICE 'PASS corrected multipart start/part/finish evidence and actual replacement CHECKs; no legacy route activation';
END $legacy$;
-- Retire legacy fixture rows and functions before testing canonical work.
ROLLBACK TO SAVEPOINT multipart_compatibility;
RELEASE SAVEPOINT multipart_compatibility;

\i :spend_functions
REVOKE ALL ON FUNCTION tw_identity.storage_spend_v2(uuid,uuid,integer,text,text,integer,bigint,text,text) FROM PUBLIC,anon,authenticated;
DO $canonical$
DECLARE a tw_identity.storage_attempts_v2%rowtype; org uuid; invoice uuid; res uuid; aid uuid:=gen_random_uuid(); op uuid; i int;
 provider text:=repeat('m',512); action text; part int; bytes bigint; h1 text; h2 text;
 old_used bigint; old_reserved bigint; initial_hold bigint;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE transfer_kind='multipart';
 SELECT org_id INTO STRICT org FROM tw_identity.data_submissions WHERE id=a.submission_id;
 SELECT invoice_id INTO STRICT invoice FROM tw_billing_private.organization_entitlement WHERE org_id=org;
 SELECT id INTO STRICT res FROM tw_identity.attachment_reservations r WHERE r.org_id=org AND NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 t WHERE t.applicant_reservation_id=r.id);
 -- Restore synthetic term only to admit one new attempt; preserve existing
 -- unresolved attempt and its hold. No provider or hosted operation.
 UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()+interval '1 hour' WHERE invoice_id=invoice;
 INSERT INTO tw_identity.storage_attempts_v2(attempt_id,applicant_reservation_id,submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,expected_bytes,expected_sha256,expected_mime,transfer_kind,part_bytes,part_count,expires_at)
 VALUES(aid,res,a.submission_id,a.actor_id,a.session_id,a.destination_id,a.fingerprint,a.mode,gen_random_uuid(),a.slot_id,a.draft_revision,a.expected_bytes,a.expected_sha256,a.expected_mime,'multipart',a.part_bytes,a.part_count,clock_timestamp()+interval '1 hour');
 SELECT remaining_bytes INTO STRICT initial_hold FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id;
 BEGIN
  PERFORM tw_identity.storage_spend_v2(aid,gen_random_uuid(),1,'finish',repeat('a',64),NULL,NULL,NULL,NULL);
  RAISE EXCEPTION 'out-of-order finish admitted';
 EXCEPTION WHEN serialization_failure THEN NULL;
 END;
 FOR i IN 1..4 LOOP
  op:=gen_random_uuid();
  action:=CASE WHEN i=1 THEN 'start' WHEN i=4 THEN 'finish' ELSE 'part' END;
  part:=CASE WHEN action='part' THEN i-1 ELSE NULL END;
  bytes:=CASE WHEN action='part' THEN a.part_bytes ELSE NULL END;
  h1:=CASE WHEN action='part' THEN repeat('b',40) ELSE NULL END;
  h2:=CASE WHEN action='part' THEN repeat('c',64) ELSE NULL END;
  IF tw_identity.storage_spend_v2(aid,op,i,action,repeat('d',64),part,bytes,h1,h2) IS DISTINCT FROM true THEN RAISE EXCEPTION 'canonical spend denied'; END IF;
  IF tw_identity.storage_spend_v2(aid,op,i,action,repeat('d',64),part,bytes,h1,h2) IS DISTINCT FROM false THEN RAISE EXCEPTION 'duplicate dispatch authorized'; END IF;
  BEGIN
   PERFORM tw_identity.storage_spend_v2(aid,gen_random_uuid(),i+1,'finish',repeat('d',64),NULL,NULL,NULL,NULL);
   RAISE EXCEPTION 'unacknowledged dispatch did not block new spend';
  EXCEPTION WHEN serialization_failure THEN NULL;
  END;
  IF i=1 THEN
   BEGIN
    PERFORM tw_identity.storage_observe_v2(aid,op,repeat('d',64),repeat('e',64),repeat('x',513));
    RAISE EXCEPTION 'overlong multipart session accepted';
   EXCEPTION WHEN serialization_failure THEN NULL;
   END;
  ELSE
   BEGIN
    PERFORM tw_identity.storage_observe_v2(aid,op,repeat('d',64),repeat('e',64),'different-session');
    RAISE EXCEPTION 'wrong provider session accepted';
   EXCEPTION WHEN serialization_failure THEN NULL;
   END;
  END IF;
  IF tw_identity.storage_observe_v2(aid,op,repeat('d',64),repeat('e',64),provider) IS DISTINCT FROM true THEN RAISE EXCEPTION 'canonical observation denied'; END IF;
  SELECT used_bytes,reserved_bytes INTO STRICT old_used,old_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
  IF tw_identity.storage_observe_v2(aid,op,repeat('d',64),repeat('e',64),provider) IS DISTINCT FROM false
  OR NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=old_used AND reserved_bytes=old_reserved) THEN RAISE EXCEPTION 'canonical observation replay charged twice'; END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE attempt_id=aid AND phase='stored' AND generation=provider AND provider_session=provider AND published_at IS NULL)
 OR (SELECT count(*) FROM tw_identity.storage_dispatch_v2 WHERE attempt_id=aid AND state='acknowledged')<>4
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aid)<=0
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id) IS DISTINCT FROM initial_hold THEN RAISE EXCEPTION 'canonical multipart completion or reserve mismatch'; END IF;
 PERFORM pg_temp.assert_storage_meter(org);
 RAISE NOTICE 'PASS canonical multipart spend/observe start, two parts and finish: exact replay, scope, sequencing and independent reserves';
END $canonical$;
