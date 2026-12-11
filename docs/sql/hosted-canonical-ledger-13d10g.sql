-- 13D10G: inactive storage ledger foundation. Atomic migration.
-- No dispatch function, caller grants, budget seed, cleanup or activation.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate,tw_identity.attachment_reservations,tw_identity.approval_output_reservations,tw_identity.attachment_transfer_attempts,tw_identity.multipart_upload_sessions,tw_identity.attachment_destinations IN ACCESS EXCLUSIVE MODE;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL pg_catalog.jsonb_each(pg_catalog.to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles rr WHERE rr.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_catalog.pg_has_role('authenticator',rr.oid,'MEMBER'))
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login') AND rolcanlogin)
 OR EXISTS(SELECT 1 FROM tw_identity.attachment_reservations)
 OR EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations)
 OR EXISTS(SELECT 1 FROM tw_identity.attachment_transfer_attempts)
 OR EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.attachment_destinations)
 THEN RAISE EXCEPTION 'Canonical v2 requires disabled empty storage';END IF;
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relname LIKE 'storage_%_v2')
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='tw_identity' AND p.proname LIKE 'storage_%_v2')
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='tw_storage_v2_registry_owner')
 THEN RAISE EXCEPTION 'Canonical v2 collision';END IF;
END $preflight$;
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
 generation text check(generation ~ '^[A-Za-z0-9._-]{1,512}$'),
 provider_session text check(provider_session ~ '^[A-Za-z0-9._-]{1,512}$'),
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

-- Each mutation gets a distinct one-use operation identity and exact
-- argument digest (keyed by trusted host, excluding persisted secrets).
-- An outstanding operation is treated as uncertain after loss of its
-- acknowledgment, even if an HTTP request was never actually sent.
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
create unique index storage_dispatch_v2_pending on tw_identity.storage_dispatch_v2(attempt_id)
 where state in ('spent','unknown');
create unique index storage_dispatch_v2_part on tw_identity.storage_dispatch_v2(attempt_id,part_number)
 where action='part';
create unique index storage_dispatch_v2_once on tw_identity.storage_dispatch_v2(attempt_id,action)
 where action<>'part';

alter table tw_identity.storage_attempts_v2 enable row level security;
alter table tw_identity.storage_dispatch_v2 enable row level security;
create table tw_identity.storage_attempt_budget_v2 (
 singleton boolean primary key check(singleton),
 max_held_attempts integer not null check(max_held_attempts between 1 and 1024),
 max_held_bytes bigint not null check(max_held_bytes between 1 and 10737418240)
);
create table tw_identity.storage_destination_budget_v2 (
 destination_id uuid primary key references tw_identity.attachment_destinations(id),
 max_held_attempts integer not null check(max_held_attempts between 1 and 1024),
 max_held_bytes bigint not null check(max_held_bytes between 1 and 10737418240)
);
alter table tw_identity.storage_attempt_budget_v2 enable row level security;
alter table tw_identity.storage_destination_budget_v2 enable row level security;
create index storage_attempts_v2_destination on tw_identity.storage_attempts_v2(destination_id);
alter table tw_identity.storage_attempts_v2
 add column published_at timestamptz,
 add column publication_receipt jsonb,
 add constraint storage_publication_v2 check(
 (published_at is null and publication_receipt is null) or
 (published_at is not null and phase='stored' and generation is not null and publication_receipt is not null
 and jsonb_typeof(publication_receipt)='object' and published_at>=created_at));
alter table tw_identity.storage_attempts_v2
 add column recovery_frozen_at timestamptz,
 add column cleaned_at timestamptz,
 add constraint storage_cleaned_v2 check(cleaned_at is null or
 (phase='stored' and recovery_frozen_at is not null and cleaned_at>=recovery_frozen_at));
CREATE ROLE tw_storage_v2_registry_owner NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE TABLE tw_identity.storage_object_identity_v2(
 object_id uuid PRIMARY KEY,
 reservation_kind text NOT NULL CHECK(reservation_kind IN ('applicant','output')),
 reservation_id uuid NOT NULL,
 destination_id uuid NOT NULL REFERENCES tw_identity.attachment_destinations(id),
 slot_id uuid NOT NULL,
 UNIQUE(reservation_kind,reservation_id),
 UNIQUE(object_id,reservation_kind,reservation_id,destination_id,slot_id)
);
ALTER TABLE tw_identity.storage_object_identity_v2 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_identity.storage_attempts_v2
 ADD COLUMN reservation_kind text GENERATED ALWAYS AS (CASE WHEN applicant_reservation_id IS NOT NULL THEN 'applicant' ELSE 'output' END) STORED,
 ADD COLUMN reservation_key uuid GENERATED ALWAYS AS (coalesce(applicant_reservation_id,output_reservation_id)) STORED,
 ADD CONSTRAINT storage_attempt_object_identity_v2 FOREIGN KEY(object_id,reservation_kind,reservation_key,destination_id,slot_id)
 REFERENCES tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id,slot_id);
CREATE FUNCTION tw_identity.storage_register_object_v2() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $registry$
DECLARE k text;
BEGIN
 IF tg_table_schema<>'tw_identity' OR current_user<>'tw_storage_v2_registry_owner' THEN RAISE EXCEPTION 'Object registry denied' USING errcode='42501';END IF;
 IF tg_table_name='attachment_reservations' THEN k:='applicant';
 ELSIF tg_table_name='approval_output_reservations' THEN k:='output';
 ELSE RAISE EXCEPTION 'Object registry denied' USING errcode='42501';END IF;
 IF tg_op='UPDATE' THEN
  IF (new.id,new.object_id,new.destination_id,new.slot_id) IS DISTINCT FROM (old.id,old.object_id,old.destination_id,old.slot_id) THEN RAISE EXCEPTION 'Object and slot immutable' USING errcode='40001';END IF;
 ELSIF tg_op='INSERT' THEN
  INSERT INTO tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id,slot_id)
  VALUES(new.object_id,k,new.id,new.destination_id,new.slot_id);
 ELSE RAISE EXCEPTION 'Object registry denied' USING errcode='42501';END IF;
 RETURN new;
END $registry$;
CREATE TRIGGER storage_applicant_object_insert_v2 AFTER INSERT ON tw_identity.attachment_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_register_object_v2();
CREATE TRIGGER storage_output_object_insert_v2 AFTER INSERT ON tw_identity.approval_output_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_register_object_v2();
CREATE TRIGGER storage_applicant_object_immutable_v2 BEFORE UPDATE ON tw_identity.attachment_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_register_object_v2();
CREATE TRIGGER storage_output_object_immutable_v2 BEFORE UPDATE ON tw_identity.approval_output_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_register_object_v2();
CREATE FUNCTION tw_identity.storage_deny_history_change_v2() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $deny$
BEGIN RAISE EXCEPTION 'Storage history cannot be removed or rewritten' USING errcode='40001';END $deny$;
CREATE TRIGGER storage_registry_immutable_v2 BEFORE UPDATE OR DELETE ON tw_identity.storage_object_identity_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER storage_history_no_truncate_0_v2 BEFORE TRUNCATE ON tw_identity.storage_object_identity_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER storage_history_no_truncate_1_v2 BEFORE TRUNCATE ON tw_identity.storage_attempts_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER storage_history_no_truncate_2_v2 BEFORE TRUNCATE ON tw_identity.storage_dispatch_v2 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER storage_attempt_no_delete_v2 BEFORE DELETE ON tw_identity.storage_attempts_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER storage_dispatch_no_delete_v2 BEFORE DELETE ON tw_identity.storage_dispatch_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE FUNCTION tw_identity.storage_guard_attempt_v2() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $attempt$
BEGIN
 IF tg_op='INSERT' THEN
  IF new.phase<>'reserved' OR new.generation IS NOT NULL OR new.provider_session IS NOT NULL OR new.published_at IS NOT NULL OR new.publication_receipt IS NOT NULL OR new.recovery_frozen_at IS NOT NULL OR new.cleaned_at IS NOT NULL
  THEN RAISE EXCEPTION 'Attempt initial state denied' USING errcode='40001';END IF;
  RETURN new;
 END IF;
 IF (new.attempt_id,new.applicant_reservation_id,new.output_reservation_id,new.output_draft_id,new.submission_id,new.actor_id,new.session_id,new.destination_id,new.fingerprint,new.mode,new.object_id,new.slot_id,new.draft_revision,new.case_revision,new.expected_bytes,new.expected_sha256,new.expected_mime,new.transfer_kind,new.part_bytes,new.part_count,new.created_at,new.expires_at)
 IS DISTINCT FROM
 (old.attempt_id,old.applicant_reservation_id,old.output_reservation_id,old.output_draft_id,old.submission_id,old.actor_id,old.session_id,old.destination_id,old.fingerprint,old.mode,old.object_id,old.slot_id,old.draft_revision,old.case_revision,old.expected_bytes,old.expected_sha256,old.expected_mime,old.transfer_kind,old.part_bytes,old.part_count,old.created_at,old.expires_at)
 OR (old.generation IS NOT NULL AND new.generation IS DISTINCT FROM old.generation)
 OR (old.provider_session IS NOT NULL AND new.provider_session IS DISTINCT FROM old.provider_session)
 OR (old.phase IN ('uncertain','stored') AND new.phase IS DISTINCT FROM old.phase)
 OR (old.phase='executing' AND new.phase='reserved')
 OR (old.published_at IS NOT NULL AND (new.published_at,new.publication_receipt) IS DISTINCT FROM (old.published_at,old.publication_receipt))
 OR new.cleaned_at IS DISTINCT FROM old.cleaned_at
 OR (old.recovery_frozen_at IS NOT NULL AND (to_jsonb(new)-ARRAY['reservation_kind','reservation_key']) IS DISTINCT FROM (to_jsonb(old)-ARRAY['reservation_kind','reservation_key']))
 THEN RAISE EXCEPTION 'Attempt history immutable' USING errcode='40001';END IF;
 RETURN new;
END $attempt$;
CREATE TRIGGER storage_guard_attempt_v2 BEFORE INSERT OR UPDATE ON tw_identity.storage_attempts_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_guard_attempt_v2();
CREATE FUNCTION tw_identity.storage_guard_dispatch_v2() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $dispatch$
DECLARE a tw_identity.storage_attempts_v2%ROWTYPE;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=new.attempt_id FOR UPDATE;
 IF a.recovery_frozen_at IS NOT NULL OR a.published_at IS NOT NULL OR a.cleaned_at IS NOT NULL THEN RAISE EXCEPTION 'Attempt unavailable' USING errcode='40001';END IF;
 IF tg_op='INSERT' THEN
  IF new.state<>'spent' OR a.phase NOT IN ('reserved','executing') OR a.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'Dispatch initial state denied' USING errcode='40001';END IF;
 ELSIF (new.operation_id,new.attempt_id,new.sequence,new.action,new.part_number,new.part_length,new.part_sha1,new.part_sha256,new.intent_digest,new.spent_at)
 IS DISTINCT FROM (old.operation_id,old.attempt_id,old.sequence,old.action,old.part_number,old.part_length,old.part_sha1,old.part_sha256,old.intent_digest,old.spent_at)
 OR old.state<>'spent' OR new.state NOT IN ('acknowledged','unknown')
 THEN RAISE EXCEPTION 'Dispatch evidence immutable' USING errcode='40001';END IF;
 RETURN new;
END $dispatch$;
CREATE TRIGGER storage_guard_dispatch_v2 BEFORE INSERT OR UPDATE ON tw_identity.storage_dispatch_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_guard_dispatch_v2();
REVOKE ALL ON TABLE tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2,tw_identity.storage_object_identity_v2 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_api_login,tw_attachment_cleanup,tw_attachment_cleanup_login,tw_storage_v2_registry_owner;
REVOKE ALL ON FUNCTION tw_identity.storage_register_object_v2(),tw_identity.storage_deny_history_change_v2(),tw_identity.storage_guard_attempt_v2(),tw_identity.storage_guard_dispatch_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_api_login,tw_attachment_cleanup,tw_attachment_cleanup_login,tw_storage_v2_registry_owner;
GRANT USAGE ON SCHEMA tw_identity TO tw_storage_v2_registry_owner;
GRANT INSERT(object_id,reservation_kind,reservation_id,destination_id,slot_id) ON tw_identity.storage_object_identity_v2 TO tw_storage_v2_registry_owner;
CREATE POLICY storage_registry_insert_v2 ON tw_identity.storage_object_identity_v2 FOR INSERT TO tw_storage_v2_registry_owner WITH CHECK(true);
GRANT tw_storage_v2_registry_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
GRANT CREATE ON SCHEMA tw_identity TO tw_storage_v2_registry_owner;
ALTER FUNCTION tw_identity.storage_register_object_v2() OWNER TO tw_storage_v2_registry_owner;
REVOKE CREATE ON SCHEMA tw_identity FROM tw_storage_v2_registry_owner;
REVOKE tw_storage_v2_registry_owner FROM postgres GRANTED BY postgres RESTRICT;
DO $invariants$
DECLARE installer_oid oid; registry_oid oid; rel record; fn record;
BEGIN
 SELECT oid INTO STRICT installer_oid FROM pg_roles WHERE rolname='postgres';
 SELECT oid INTO STRICT registry_oid FROM pg_roles WHERE rolname='tw_storage_v2_registry_owner';
 IF EXISTS(SELECT 1 FROM pg_auth_members WHERE member=registry_oid OR (roleid=registry_oid AND (member<>installer_oid OR set_option OR inherit_option)))
 OR has_schema_privilege(registry_oid,'tw_identity','CREATE') THEN RAISE EXCEPTION 'Unexpected registry privilege';END IF;
 FOR rel IN SELECT c.oid,c.relname,c.relowner,c.relrowsecurity FROM (VALUES ('storage_attempts_v2'),('storage_dispatch_v2'),('storage_attempt_budget_v2'),('storage_destination_budget_v2'),('storage_object_identity_v2')) v(name) LEFT JOIN pg_class c ON c.oid=to_regclass('tw_identity.'||v.name)
 LOOP
  IF rel.oid IS NULL OR rel.relowner<>installer_oid OR NOT rel.relrowsecurity
  OR EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a WHERE c.oid=rel.oid AND a.grantee<>installer_oid)
  OR EXISTS(SELECT 1 FROM pg_attribute a CROSS JOIN LATERAL aclexplode(a.attacl) x WHERE a.attrelid=rel.oid AND x.grantee<>installer_oid AND NOT (rel.relname='storage_object_identity_v2' AND x.grantee=registry_oid AND x.privilege_type='INSERT' AND NOT x.is_grantable AND a.attname IN ('object_id','reservation_kind','reservation_id','destination_id','slot_id')))
  OR EXISTS(SELECT 1 FROM pg_policy p WHERE p.polrelid=rel.oid AND NOT (rel.relname='storage_object_identity_v2' AND p.polname='storage_registry_insert_v2' AND p.polroles=ARRAY[registry_oid] AND p.polcmd='a'))
  THEN RAISE EXCEPTION 'Unexpected relation permission';END IF;
 END LOOP;
 FOR fn IN SELECT p.oid,p.proowner,p.prosecdef,p.proconfig,v.definer FROM (VALUES ('tw_identity.storage_register_object_v2()',true),('tw_identity.storage_deny_history_change_v2()',false),('tw_identity.storage_guard_attempt_v2()',false),('tw_identity.storage_guard_dispatch_v2()',false)) v(sig,definer) LEFT JOIN pg_proc p ON p.oid=to_regprocedure(v.sig)
 LOOP
  IF fn.oid IS NULL OR fn.proowner IS DISTINCT FROM (CASE WHEN fn.definer THEN registry_oid ELSE installer_oid END)
  OR fn.prosecdef IS DISTINCT FROM fn.definer OR coalesce('search_path=""'=ANY(fn.proconfig),false) IS NOT TRUE
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=fn.oid AND a.grantee<>p.proowner)
  THEN RAISE EXCEPTION 'Unexpected ledger function permission';END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2) THEN RAISE EXCEPTION 'V2 foundation must remain empty';END IF;
END $invariants$;
