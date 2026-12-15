-- Disposable-only accounting of storage attempts on real core tables.
-- The fixture models trusted ledger transitions directly, not provider
-- authorization, physical object evidence or the full canonical ledger.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR to_regclass('tw_identity.database_attempt_completion_v1') IS NOT NULL
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.attachment_reservations)
 THEN RAISE EXCEPTION 'Expected isolated enrollment checkpoint'; END IF;
END $guard$;
-- Replace the empty minimal enrollment dependencies with fixture-specific
-- reservation columns. The two canonical ledger CREATE TABLE definitions
-- below are taken from 13D10G; the transfer/commit tables from D2 transfer.
DROP TABLE tw_identity.storage_attempts_v2;
ALTER TABLE tw_identity.attachment_reservations
 ADD COLUMN id uuid PRIMARY KEY,
 ADD COLUMN destination_id uuid NOT NULL REFERENCES tw_identity.attachment_destinations(id),
 ADD COLUMN released_at timestamptz,
 ADD COLUMN release_reason text,
 ADD COLUMN cleanup_key uuid,
 ADD COLUMN cleanup_requested_at timestamptz,
 ADD COLUMN group_id uuid,
 ADD COLUMN submission_id uuid,
 ADD COLUMN applicant_id uuid,
 ADD COLUMN object_id uuid,
 ADD COLUMN slot_id uuid,
 ADD COLUMN rule_version integer,
 ADD COLUMN expected_bytes bigint,
 ADD COLUMN expected_sha256 text,
 ADD COLUMN expected_mime text,
 ADD COLUMN expires_at timestamptz;
ALTER TABLE tw_identity.approval_output_drafts ADD COLUMN id uuid PRIMARY KEY;
create table tw_identity.approval_output_releases(
 draft_id uuid primary key references tw_identity.approval_output_drafts(id),
 submission_id uuid not null unique references tw_identity.data_submissions(id),
 case_revision integer not null check(case_revision>0),
 draft_revision integer not null check(draft_revision>0),
 released_by uuid not null references tw_identity.principals(id),
 released_at timestamptz not null default now()
);
ALTER TABLE tw_identity.approval_output_releases ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_identity.approval_output_releases FROM PUBLIC,anon,authenticated;
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.approval_output_releases FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TABLE tw_identity.approval_output_reservations(id uuid PRIMARY KEY);
create table tw_identity.storage_attempts_v2 (
 attempt_id uuid primary key,
 applicant_reservation_id uuid unique references tw_identity.attachment_reservations(id),
 output_reservation_id uuid unique references tw_identity.approval_output_reservations(id),
 output_draft_id uuid references tw_identity.approval_output_drafts(id),
 submission_id uuid not null references tw_identity.data_submissions(id),
 actor_id uuid not null references tw_identity.principals(id),
 session_id uuid not null,
 destination_id uuid not null references tw_identity.attachment_destinations(id),
 fingerprint text not null check(fingerprint ~ '^[0-9a-f]{64}$'),
 mode text not null check(mode in ('byos','talaworks_managed')),
 object_id uuid not null unique,
 slot_id uuid not null,
 draft_revision integer not null check(draft_revision>0),
 case_revision integer check(case_revision>0),
 expected_bytes bigint not null check(expected_bytes between 1 and 10485760),
 expected_sha256 text not null check(expected_sha256 ~ '^[0-9a-f]{64}$'),
 expected_mime text not null check(length(expected_mime) between 1 and 128),
 transfer_kind text not null check(transfer_kind in ('single','multipart')),
 part_bytes bigint,
 part_count integer,
 phase text not null default 'reserved' check(phase in ('reserved','executing','uncertain','stored')),
 generation text check(length(generation) BETWEEN 1 AND 512 AND generation !~ '[^A-Za-z0-9._-]'),
 provider_session text check(length(provider_session) BETWEEN 1 AND 512 AND provider_session !~ '[^A-Za-z0-9._-]'),
 created_at timestamptz not null default clock_timestamp(),
 expires_at timestamptz not null,
 unique(destination_id,generation),
 unique(destination_id,provider_session),
 check(expires_at>created_at),
 check((applicant_reservation_id is not null and output_reservation_id is null and output_draft_id is null and case_revision is null)
    or (applicant_reservation_id is null and output_reservation_id is not null and output_draft_id is not null and case_revision is not null)),
 check((transfer_kind='single' and part_bytes is null and part_count is null and provider_session is null)
    or (transfer_kind='multipart' and part_bytes is not null and part_count is not null and part_bytes between 5000000 and expected_bytes-1 and part_count between 2 and 10000 and part_count=(expected_bytes+part_bytes-1)/part_bytes)),
 check((phase='stored')=(generation is not null)),
 check(transfer_kind<>'multipart' or generation is null or (provider_session is not null and generation=provider_session))
);
create table tw_identity.storage_dispatch_v2 (
 operation_id uuid primary key,
 attempt_id uuid not null references tw_identity.storage_attempts_v2(attempt_id),
 sequence integer not null check(sequence between 1 and 10002),
 action text not null check(action in ('put','start','part','finish')),
 part_number integer,
 part_length bigint,
 part_sha1 text,
 part_sha256 text,
 intent_digest text not null check(intent_digest ~ '^[0-9a-f]{64}$'),
 state text not null default 'spent' check(state in ('spent','acknowledged','unknown')),
 spent_at timestamptz not null default clock_timestamp(),
 observed_at timestamptz,
 result_digest text check(result_digest ~ '^[0-9a-f]{64}$'),
 unique(attempt_id,sequence),
 check((action='part' and part_number is not null and part_number between 1 and 10000
        and part_length is not null and part_length between 1 and 10485760
        and part_sha1 is not null and part_sha1 ~ '^[0-9a-f]{40}$'
        and part_sha256 is not null and part_sha256 ~ '^[0-9a-f]{64}$')
    or (action<>'part' and part_number is null and part_length is null and part_sha1 is null and part_sha256 is null)),
 check((state='spent' and observed_at is null and result_digest is null)
    or (state='unknown' and observed_at is not null and result_digest is null)
    or (state='acknowledged' and observed_at is not null and result_digest is not null)),
 check(observed_at is null or observed_at>=spent_at)
);
create table tw_identity.committed_attachments(
 id uuid primary key default gen_random_uuid(),reservation_id uuid not null unique references tw_identity.attachment_reservations(id),
 committed_at timestamptz not null default now()
);
create table tw_identity.attachment_transfer_attempts(
 reservation_id uuid primary key references tw_identity.attachment_reservations(id),
 attempt_id uuid not null unique default gen_random_uuid(),draft_revision integer not null check(draft_revision>0),
 state text not null default 'claimed' check(state in ('claimed','stored','committed')),
 generation text check(length(generation) between 1 and 512),claimed_at timestamptz not null default now(),
 stored_at timestamptz,committed_at timestamptz,
 check((state='claimed' and generation is null and stored_at is null and committed_at is null) or
 (state='stored' and generation is not null and stored_at is not null and committed_at is null) or
 (state='committed' and generation is not null and stored_at is not null and committed_at is not null))
);
ALTER TABLE tw_identity.storage_attempts_v2
 ADD COLUMN published_at timestamptz,
 ADD COLUMN publication_receipt jsonb,
 ADD CONSTRAINT storage_publication_v2 CHECK(
 (published_at IS NULL AND publication_receipt IS NULL) OR
 (published_at IS NOT NULL AND phase='stored' AND generation IS NOT NULL AND publication_receipt IS NOT NULL
 AND jsonb_typeof(publication_receipt)='object' AND published_at>=created_at));
ALTER TABLE tw_identity.storage_attempts_v2
 ADD COLUMN recovery_frozen_at timestamptz,
 ADD COLUMN cleaned_at timestamptz,
 ADD CONSTRAINT storage_cleaned_v2 CHECK(cleaned_at IS NULL OR
 (phase='stored' AND recovery_frozen_at IS NOT NULL AND cleaned_at>=recovery_frozen_at));
CREATE TABLE tw_identity.database_attempt_completion_v1(
 attempt_id uuid PRIMARY KEY REFERENCES tw_identity.storage_attempts_v2(attempt_id),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 initial_bytes bigint NOT NULL CHECK(initial_bytes BETWEEN 69632 AND 41033728),
 remaining_bytes bigint NOT NULL CHECK(remaining_bytes BETWEEN 0 AND initial_bytes)
);
CREATE TABLE tw_identity.storage_recovery_jobs_v2(
 job_id uuid PRIMARY KEY,
 attempt_id uuid NOT NULL UNIQUE REFERENCES tw_identity.storage_attempts_v2(attempt_id),
 operation_id uuid NOT NULL REFERENCES tw_identity.storage_dispatch_v2(operation_id),
 operator_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 operator_session uuid NOT NULL,
 approved_by uuid NOT NULL REFERENCES tw_identity.principals(id),
 destination_id uuid NOT NULL REFERENCES tw_identity.attachment_destinations(id),
 fingerprint text NOT NULL CHECK(fingerprint ~ '^[0-9a-f]{64}$'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL,
 assertion_id uuid UNIQUE,
 opened_at timestamptz,
 evidence jsonb,
 completed_at timestamptz,
 CHECK(approved_by<>operator_id),
 CHECK(expires_at>created_at AND expires_at<=created_at+interval '5 minutes'),
 CHECK((assertion_id IS NULL)=(opened_at IS NULL)),
 CHECK(opened_at IS NULL OR (opened_at>=created_at AND opened_at<expires_at)),
 CHECK((evidence IS NULL)=(completed_at IS NULL)),
 CHECK(completed_at IS NULL OR (opened_at IS NOT NULL AND completed_at>=opened_at AND completed_at<expires_at AND jsonb_typeof(evidence)='object'))
);
CREATE TABLE tw_identity.storage_removal_jobs_v3(
 job_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 attempt_id uuid NOT NULL UNIQUE REFERENCES tw_identity.storage_attempts_v2(attempt_id),
 reservation_id uuid NOT NULL UNIQUE REFERENCES tw_identity.attachment_reservations(id),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 requester_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 request_revision integer NOT NULL CHECK(request_revision>0),
 requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 approved_by uuid REFERENCES tw_identity.principals(id),
 approved_at timestamptz,
 approval_expires_at timestamptz,
 dispatch_id uuid UNIQUE,
 spent_at timestamptz,
 writer_assurance_ref text CHECK(writer_assurance_ref~'^[A-Za-z0-9._:-]{1,160}$'),
 observation_digest text CHECK(observation_digest~'^[a-f0-9]{64}$'),
 observed_at timestamptz,
 state text NOT NULL DEFAULT 'requested' CHECK(state IN ('requested','approved','spent','unknown','observed')),
 CHECK(approved_by IS NULL OR approved_by<>requester_id),
 CHECK((approved_by IS NULL)=(approved_at IS NULL) AND (approved_at IS NULL)=(approval_expires_at IS NULL)),
 CHECK(approval_expires_at IS NULL OR approval_expires_at>approved_at),
 CHECK((dispatch_id IS NULL)=(spent_at IS NULL) AND (spent_at IS NULL)=(writer_assurance_ref IS NULL)),
 CHECK((observation_digest IS NULL)=(observed_at IS NULL)),
 CHECK(
 (state='requested' AND approved_at IS NULL AND spent_at IS NULL AND observed_at IS NULL) OR
 (state='approved' AND approved_at IS NOT NULL AND spent_at IS NULL AND observed_at IS NULL) OR
 (state IN ('spent','unknown') AND approved_at IS NOT NULL AND spent_at IS NOT NULL AND observed_at IS NULL) OR
 (state='observed' AND approved_at IS NOT NULL AND spent_at IS NOT NULL AND observed_at IS NOT NULL)
 )
);
DO $install$
DECLARE tbl text;
BEGIN
 FOREACH tbl IN ARRAY ARRAY['storage_attempts_v2','storage_dispatch_v2','database_attempt_completion_v1','storage_recovery_jobs_v2','storage_removal_jobs_v3','attachment_reservations','attachment_transfer_attempts','committed_attachments','approval_output_reservations'] LOOP
  EXECUTE format('ALTER TABLE tw_identity.%I ENABLE ROW LEVEL SECURITY',tbl);
  EXECUTE format('REVOKE ALL ON TABLE tw_identity.%I FROM PUBLIC,anon,authenticated',tbl);
  IF tbl NOT IN ('database_attempt_completion_v1','approval_output_reservations') THEN
   EXECUTE format('CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.%I FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1()',tbl);
  END IF;
 END LOOP;
END $install$;
-- Original lock function with exact candidate budget table shape.
CREATE TABLE tw_identity.storage_attempt_budget_v2 (
 singleton boolean primary key check(singleton),
 max_held_attempts integer not null check(max_held_attempts between 1 and 1024),
 max_held_bytes bigint not null check(max_held_bytes between 1 and 10737418240)
);
ALTER TABLE tw_identity.storage_attempt_budget_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_identity.storage_attempt_budget_v2 FROM PUBLIC,anon,authenticated;
INSERT INTO tw_identity.storage_attempt_budget_v2 VALUES(true,10,100000000);
\i :observation_functions
REVOKE ALL ON FUNCTION tw_identity.storage_lock_budget_v2(),tw_identity.storage_observe_v2(uuid,uuid,text,text,text) FROM PUBLIC,anon,authenticated;
-- Exercise the exact corrected predicate, including nullable CHECK semantics.
DO $identifier$
DECLARE v text; n integer;
BEGIN
 FOR n IN SELECT unnest(ARRAY[1,255,256,512]) LOOP
  v:=repeat('a',n);
  IF (length(v) BETWEEN 1 AND 512 AND v !~ '[^A-Za-z0-9._-]') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Valid identifier rejected: %',n; END IF;
 END LOOP;
 FOREACH v IN ARRAY ARRAY['',repeat('a',513),'bad/value','bad value',E'a\nb','é'] LOOP
  IF (length(v) BETWEEN 1 AND 512 AND v !~ '[^A-Za-z0-9._-]') IS DISTINCT FROM false THEN RAISE EXCEPTION 'Invalid identifier accepted'; END IF;
 END LOOP;
 IF (length(NULL::text) BETWEEN 1 AND 512 AND NULL::text !~ '[^A-Za-z0-9._-]') IS NOT NULL THEN RAISE EXCEPTION 'Nullable constraint changed'; END IF;
 RAISE NOTICE 'PASS identifier compatibility: 1, 255, 256, 512 accepted; invalid length/characters rejected';
END $identifier$;
-- Independent recomputation includes exact attempt and dispatch rows and
-- every additional metered fixture relation. Reconcile both hold families.
CREATE FUNCTION pg_temp.assert_storage_meter(p_org uuid,p_offset bigint DEFAULT 0)
RETURNS void LANGUAGE plpgsql AS $meter$
DECLARE tbl text; charge bigint; total bigint:=0; q tw_identity.organization_database_quota_v1%rowtype;
BEGIN
 FOREACH tbl IN ARRAY ARRAY['organizations','memberships','invitations','audit','groups','group_grants','group_intake_settings','group_applicants','intake_rule_versions','data_submissions','data_case_events','data_case_workflow','attachment_destinations','attachment_reservations','attachment_transfer_attempts','committed_attachments','storage_attempts_v2','storage_dispatch_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3','approval_output_rule_versions','approval_output_drafts','approval_output_reservations','approval_output_releases'] LOOP
  EXECUTE format('SELECT coalesce(sum(octet_length(convert_to(to_jsonb(t)::text,''UTF8''))),0)::bigint FROM tw_identity.%I t WHERE tw_identity.database_quota_scope_v1(%L,to_jsonb(t))=$1',tbl,tbl) INTO charge USING p_org;
  total:=total+charge;
 END LOOP;
 SELECT * INTO STRICT q FROM tw_identity.organization_database_quota_v1 WHERE org_id=p_org;
 IF q.used_bytes IS DISTINCT FROM total+p_offset THEN RAISE EXCEPTION 'Storage meter mismatch: actual %, expected %',q.used_bytes,total+p_offset; END IF;
 IF q.reserved_bytes IS DISTINCT FROM (
  SELECT coalesce(sum(remaining_bytes),0)::bigint FROM (
   SELECT remaining_bytes FROM tw_identity.database_case_completion_v1 WHERE org_id=p_org
   UNION ALL SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE org_id=p_org
  ) h
 ) THEN RAISE EXCEPTION 'Case/attempt reserve mismatch'; END IF;
END $meter$;
-- A separate applicant is needed for the later staff-output case. Keep
-- the original recovery applicant's open draft and the outsider identity intact.
INSERT INTO auth.users(id,email,email_confirmed_at)
VALUES('49800000-0000-4000-8000-000000000004','output-applicant@example.invalid',now());
INSERT INTO auth.sessions(id,user_id)
VALUES('49900000-0000-4000-8000-000000000004','49800000-0000-4000-8000-000000000004');
DO $lifecycle$
DECLARE
 owner_id uuid:='49800000-0000-4000-8000-000000000001';
 applicant uuid:='49800000-0000-4000-8000-000000000002';
 applicant_session uuid:='49900000-0000-4000-8000-000000000002';
 output_applicant uuid:='49800000-0000-4000-8000-000000000004';
 output_claim text:=jsonb_build_object('sub',output_applicant,'session_id','49900000-0000-4000-8000-000000000004')::text;
 owner_claim text:=jsonb_build_object('sub',owner_id,'session_id','49900000-0000-4000-8000-000000000001')::text;
 applicant_claim text:=jsonb_build_object('sub',applicant,'session_id',applicant_session)::text;
 org uuid; grp uuid; dest uuid; invoice uuid; draft uuid; r jsonb; rev int;
 res1 uuid:=gen_random_uuid(); res2 uuid:=gen_random_uuid(); res3 uuid:=gen_random_uuid();
 a1 uuid:=gen_random_uuid(); a2 uuid:=gen_random_uuid(); a3 uuid:=gen_random_uuid();
 dispatch1 uuid:=gen_random_uuid(); committed_id uuid:=gen_random_uuid();
 slot uuid:=gen_random_uuid(); hold1 bigint; hold2 bigint; charge bigint; delta bigint;
 old_used bigint; old_reserved bigint; offset_bytes bigint; ts timestamptz;
BEGIN
 SELECT org_id,group_id,id INTO STRICT org,grp,dest FROM tw_identity.attachment_destinations WHERE label='Independent BYOS';
 SELECT invoice_id INTO STRICT invoice FROM tw_billing_private.organization_entitlement WHERE org_id=org;
 EXECUTE 'SET LOCAL ROLE authenticated';
 PERFORM set_config('request.jwt.claims',output_claim,true);
 PERFORM public.tw_c2_session();
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 r:=public.tw_c3_group_intake_command(org,grp,(public.tw_c3_group_directory_detail(org,grp)->'group'->>'revision')::int,'update_intake',
  '{"instructions":"Storage accounting fixture","metadataFields":[{"id":"49a00000-0000-4000-8000-000000000003","label":"Reference","type":"short_text","required":true}]}'::jsonb);
 r:=public.tw_c3_group_intake_command(org,grp,(r->>'revision')::int,'update_eligibility',jsonb_build_object('mode','allowlist','applicantPrincipalIds',jsonb_build_array(applicant,output_applicant),'confirmScopeChange',true));
 r:=public.tw_d1_publish_rules(org,grp,(r->>'revision')::int,'concurrent');
 PERFORM public.tw_d1_set_intake(org,grp,(r->>'revision')::int,'open',true);
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 r:=public.tw_d1_create_draft(org,grp,1,gen_random_uuid());draft:=(r->>'submissionId')::uuid;
 rev:=(r->>'revision')::int;
 EXECUTE 'RESET ROLE';
 -- These are direct synthetic trusted ledger inserts. They isolate the
 -- accounting trigger from provider transport and full storage guards.
 INSERT INTO tw_identity.attachment_reservations(org_id,id,destination_id) VALUES(org,res1,dest),(org,res2,dest),(org,res3,dest);
 INSERT INTO tw_identity.attachment_transfer_attempts(reservation_id,attempt_id,draft_revision) VALUES(res1,a1,rev),(res2,a2,rev);
 SELECT limit_bytes-used_bytes-reserved_bytes INTO STRICT offset_bytes FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 -- Capacity for only a single-attempt hold plus its exact row charge is
 -- tested independently below with an artificial exhausted counter.
 UPDATE tw_identity.organization_database_quota_v1 SET used_bytes=used_bytes+offset_bytes WHERE org_id=org RETURNING used_bytes,reserved_bytes INTO old_used,old_reserved;
 BEGIN
  INSERT INTO tw_identity.storage_attempts_v2(attempt_id,applicant_reservation_id,submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,expected_bytes,expected_sha256,expected_mime,transfer_kind,expires_at)
  VALUES(a3,res3,draft,applicant,applicant_session,dest,repeat('a',64),'byos',gen_random_uuid(),slot,rev,100,repeat('b',64),'application/pdf','single',clock_timestamp()+interval '1 hour');
  RAISE EXCEPTION 'full-capacity attempt accepted';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'Organization database capacity unavailable' THEN RAISE; END IF;
 END;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE attempt_id=a3) OR EXISTS(SELECT 1 FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a3)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=old_used AND reserved_bytes=old_reserved) THEN RAISE EXCEPTION 'denied attempt leaked hold or usage'; END IF;
 PERFORM pg_temp.assert_storage_meter(org,offset_bytes);
 UPDATE tw_identity.organization_database_quota_v1 SET used_bytes=used_bytes-offset_bytes WHERE org_id=org;
 INSERT INTO tw_identity.storage_attempts_v2(attempt_id,applicant_reservation_id,submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,expected_bytes,expected_sha256,expected_mime,transfer_kind,part_bytes,part_count,expires_at)
 VALUES
 (a1,res1,draft,applicant,applicant_session,dest,repeat('a',64),'byos',gen_random_uuid(),slot,rev,100,repeat('b',64),'application/pdf','single',NULL,NULL,clock_timestamp()+interval '1 hour'),
 (a2,res2,draft,applicant,applicant_session,dest,repeat('a',64),'byos',gen_random_uuid(),slot,rev,10000000,repeat('c',64),'application/pdf','multipart',5000000,2,clock_timestamp()+interval '1 hour');
 IF NOT EXISTS(SELECT 1 FROM tw_identity.database_attempt_completion_v1 h JOIN tw_identity.storage_attempts_v2 t USING(attempt_id) WHERE h.attempt_id=a1 AND h.initial_bytes=69632 AND h.remaining_bytes=69632-octet_length(convert_to(to_jsonb(t)::text,'UTF8')))
 OR NOT EXISTS(SELECT 1 FROM tw_identity.database_attempt_completion_v1 h JOIN tw_identity.storage_attempts_v2 t USING(attempt_id) WHERE h.attempt_id=a2 AND h.initial_bytes=81920 AND h.remaining_bytes=81920-octet_length(convert_to(to_jsonb(t)::text,'UTF8'))) THEN RAISE EXCEPTION 'attempt hold geometry or initial charge mismatch'; END IF;
 PERFORM pg_temp.assert_storage_meter(org);
 -- A dispatch and its observation consume exactly their positive growth.
 SELECT remaining_bytes INTO STRICT hold1 FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a1;
 INSERT INTO tw_identity.storage_dispatch_v2(operation_id,attempt_id,sequence,action,intent_digest) VALUES(dispatch1,a1,1,'put',repeat('d',64));
 SELECT octet_length(convert_to(to_jsonb(t)::text,'UTF8')) INTO STRICT charge FROM tw_identity.storage_dispatch_v2 t WHERE operation_id=dispatch1;
 IF (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a1) IS DISTINCT FROM hold1-charge THEN RAISE EXCEPTION 'dispatch did not consume exact hold'; END IF;
 UPDATE tw_identity.storage_attempts_v2 SET phase='executing' WHERE attempt_id=a1;
 UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()-interval '1 minute' WHERE invoice_id=invoice;
 BEGIN
  INSERT INTO tw_identity.storage_attempts_v2(attempt_id,applicant_reservation_id,submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,expected_bytes,expected_sha256,expected_mime,transfer_kind,expires_at)
  VALUES(a3,res3,draft,applicant,applicant_session,dest,repeat('a',64),'byos',gen_random_uuid(),slot,rev,100,repeat('b',64),'application/pdf','single',clock_timestamp()+interval '1 hour');
  RAISE EXCEPTION 'expired-term attempt admitted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Current organization subscription required' THEN RAISE; END IF;
 END;
 -- Existing attempt completion must remain possible after term expiry.
 -- Execute the corrected canonical observation function, not a direct
 -- synthetic stored transition. The dispatch creation remains fixture data.
 BEGIN
  PERFORM tw_identity.storage_observe_v2(a1,dispatch1,repeat('d',64),repeat('e',64),repeat('x',513));
  RAISE EXCEPTION 'overlong observation accepted';
 EXCEPTION WHEN serialization_failure THEN
  IF SQLERRM<>'Observation unavailable' THEN RAISE; END IF;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE attempt_id=a1 AND phase='executing' AND generation IS NULL)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2 WHERE operation_id=dispatch1 AND state='spent') THEN RAISE EXCEPTION 'invalid observation changed ledger'; END IF;
 IF tw_identity.storage_observe_v2(a1,dispatch1,repeat('d',64),repeat('e',64),repeat('g',512)) IS DISTINCT FROM true THEN RAISE EXCEPTION 'valid observation denied'; END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT old_used,old_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 IF tw_identity.storage_observe_v2(a1,dispatch1,repeat('d',64),repeat('e',64),repeat('g',512)) IS DISTINCT FROM false
 OR NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=old_used AND reserved_bytes=old_reserved) THEN RAISE EXCEPTION 'observation replay changed accounting'; END IF;
 BEGIN
  PERFORM tw_identity.storage_observe_v2(a1,dispatch1,repeat('d',64),repeat('f',64),repeat('g',512));
  RAISE EXCEPTION 'conflicting observation replay accepted';
 EXCEPTION WHEN serialization_failure THEN
  IF SQLERRM<>'Observation conflict' THEN RAISE; END IF;
 END;
 RAISE NOTICE 'PASS actual corrected canonical observation: boundary, denial, replay and unchanged counters';
 UPDATE tw_identity.attachment_transfer_attempts SET state='stored',generation=repeat('g',512),stored_at=clock_timestamp() WHERE reservation_id=res1;
 SELECT remaining_bytes INTO STRICT hold1 FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a1;
 INSERT INTO tw_identity.committed_attachments(id,reservation_id) VALUES(committed_id,res1);
 SELECT octet_length(convert_to(to_jsonb(t)::text,'UTF8')) INTO STRICT charge FROM tw_identity.committed_attachments t WHERE id=committed_id;
 IF (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a1) IS DISTINCT FROM hold1-charge THEN RAISE EXCEPTION 'commit receipt charged wrong hold'; END IF;
 UPDATE tw_identity.attachment_transfer_attempts SET state='committed',committed_at=clock_timestamp() WHERE reservation_id=res1;
 UPDATE tw_identity.storage_attempts_v2 SET published_at=clock_timestamp(),publication_receipt=jsonb_build_object('attachmentId',committed_id) WHERE attempt_id=a1;
 IF (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a1) IS DISTINCT FROM 0::bigint THEN RAISE EXCEPTION 'publication did not release unused hold'; END IF;
 PERFORM pg_temp.assert_storage_meter(org);
 -- Synthetic unresolved multipart work retains its hold; expiry is not
 -- evidence of cleanup and no accounting release is inferred.
 UPDATE tw_identity.storage_attempts_v2 SET phase='uncertain',provider_session=repeat('q',512) WHERE attempt_id=a2;
 -- Synthetic unresolved dispatch, not real provider evidence.
 INSERT INTO tw_identity.storage_dispatch_v2(operation_id,attempt_id,sequence,action,part_number,part_length,part_sha1,part_sha256,intent_digest,state,observed_at)
 VALUES(gen_random_uuid(),a2,1,'part',1,5000000,repeat('a',40),repeat('b',64),repeat('d',64),'unknown',clock_timestamp()+interval '1 second');
 SELECT remaining_bytes INTO STRICT hold2 FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a2;
 INSERT INTO tw_identity.storage_recovery_jobs_v2(job_id,attempt_id,operation_id,operator_id,operator_session,approved_by,destination_id,fingerprint,expires_at)
 SELECT gen_random_uuid(),a2,operation_id,owner_id,'49900000-0000-4000-8000-000000000001',applicant,dest,repeat('a',64),clock_timestamp()+interval '4 minutes'
 FROM tw_identity.storage_dispatch_v2 WHERE attempt_id=a2;
 SELECT octet_length(convert_to(to_jsonb(t)::text,'UTF8')) INTO STRICT charge FROM tw_identity.storage_recovery_jobs_v2 t WHERE attempt_id=a2;
 IF (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a2) IS DISTINCT FROM hold2-charge THEN RAISE EXCEPTION 'recovery job did not consume exact hold'; END IF;
 SELECT remaining_bytes INTO STRICT hold2 FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a2;
 IF hold2<=0 THEN RAISE EXCEPTION 'unresolved attempt lost completion hold'; END IF;
 -- Cleanup bookkeeping for an already published object must not release
 -- an attempt reserve again. These direct writes do NOT verify actual
 -- removal authorization, evidence, provider deletion or physical usage.
 INSERT INTO tw_identity.storage_removal_jobs_v3(attempt_id,reservation_id,org_id,requester_id,request_revision,approved_by,approved_at,approval_expires_at,dispatch_id,spent_at,writer_assurance_ref,state)
 VALUES(a1,res1,org,applicant,rev,owner_id,clock_timestamp(),clock_timestamp()+interval '5 minutes',gen_random_uuid(),clock_timestamp(),'fixture-only','spent');
 UPDATE tw_identity.storage_removal_jobs_v3 SET state='unknown' WHERE attempt_id=a1;
 PERFORM pg_temp.assert_storage_meter(org);
 ts:=clock_timestamp();
 UPDATE tw_identity.storage_removal_jobs_v3 SET state='observed',observation_digest=repeat('a',64),observed_at=ts WHERE attempt_id=a1;
 UPDATE tw_identity.storage_attempts_v2 SET recovery_frozen_at=ts,cleaned_at=ts WHERE attempt_id=a1;
 UPDATE tw_identity.attachment_reservations SET released_at=ts,release_reason='verified_absent',cleanup_key=(SELECT job_id FROM tw_identity.storage_removal_jobs_v3 WHERE attempt_id=a1),cleanup_requested_at=ts WHERE id=res1;
 IF (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a1) IS DISTINCT FROM 0::bigint OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a2) IS DISTINCT FROM hold2 THEN RAISE EXCEPTION 'cleanup changed unrelated or released hold'; END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT old_used,old_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 UPDATE tw_identity.storage_attempts_v2 SET cleaned_at=ts WHERE attempt_id=a1;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=old_used AND reserved_bytes=old_reserved) THEN RAISE EXCEPTION 'unchanged cleanup charged twice'; END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE attempt_id=a3) OR EXISTS(SELECT 1 FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a3) THEN RAISE EXCEPTION 'expired attempt leaked row or hold'; END IF;
 PERFORM pg_temp.assert_storage_meter(org);
 RAISE NOTICE 'PASS storage accounting trigger: single/multipart holds, full/expired admission rollback, dispatch and receipt charge, publication release, unresolved hold and cleanup accounting';
END $lifecycle$;
