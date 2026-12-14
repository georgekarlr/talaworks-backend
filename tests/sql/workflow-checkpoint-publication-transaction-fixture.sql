-- Synthetic Phase 28 byte/reference persistence extension. Never application SQL.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_checkpoint_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_identity') IS NOT NULL
 OR to_regclass('tw_checkpoint_fixture.checkpoints') IS NULL
 OR to_regclass('tw_checkpoint_fixture.publication_attempts') IS NOT NULL
 THEN RAISE EXCEPTION 'Verified private checkpoint fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_checkpoint_fixture.high_water WHERE singleton AND revision=2)
 OR (SELECT count(*) FROM tw_checkpoint_fixture.checkpoints)<>3
 THEN RAISE EXCEPTION 'Synthetic checkpoint baseline required'; END IF;
END $guard$;
-- Exact bytes are hashed as stored. JSON is parsed only to validate bound
-- metadata. Never reconstruct a signing preimage from PostgreSQL JSONB.
-- Signature text is synthetic; neither Ed25519 authenticity nor canonical
-- manifest equivalence to real joined state is established by this fixture.
CREATE TABLE tw_checkpoint_fixture.publication_attempts(
 attempt_id uuid PRIMARY KEY,
 proposal_bytes bytea NOT NULL CHECK(octet_length(proposal_bytes) BETWEEN 1 AND 8192),
 proposal_digest text GENERATED ALWAYS AS (encode(sha256(proposal_bytes),'hex')) STORED UNIQUE,
 canonical_record bytea NOT NULL CHECK(octet_length(canonical_record) BETWEEN 1 AND 1048576),
 record_digest text GENERATED ALWAYS AS (encode(sha256(canonical_record),'hex')) STORED,
 revision bigint NOT NULL CHECK(revision BETWEEN 3 AND 128),
 previous_revision bigint GENERATED ALWAYS AS (revision-1) STORED,
 previous_digest text NOT NULL CHECK(previous_digest~'^[a-f0-9]{64}$'),
 generation bigint NOT NULL CHECK(generation BETWEEN 0 AND 4096),
 allocation_count bigint NOT NULL CHECK(allocation_count BETWEEN 0 AND 4096),
 snapshot_digest text NOT NULL CHECK(snapshot_digest~'^[a-f0-9]{64}$'),
 issued_at bigint NOT NULL CHECK(issued_at>0),
 expires_at bigint NOT NULL CHECK(expires_at>issued_at AND expires_at-issued_at<=30000),
 FOREIGN KEY(previous_revision,previous_digest) REFERENCES tw_checkpoint_fixture.checkpoints(revision,record_digest),
 UNIQUE(attempt_id,revision,record_digest,previous_digest,generation,allocation_count,snapshot_digest)
);
ALTER TABLE tw_checkpoint_fixture.checkpoints ADD COLUMN publication_attempt_id uuid UNIQUE;
ALTER TABLE tw_checkpoint_fixture.checkpoints ADD CONSTRAINT publication_attempt_required
 CHECK((revision<3 AND publication_attempt_id IS NULL) OR (revision>=3 AND publication_attempt_id IS NOT NULL));
ALTER TABLE tw_checkpoint_fixture.checkpoints ADD CONSTRAINT exact_publication_attempt
 FOREIGN KEY(publication_attempt_id,revision,record_digest,previous_digest,generation,allocation_count,snapshot_digest)
 REFERENCES tw_checkpoint_fixture.publication_attempts(attempt_id,revision,record_digest,previous_digest,generation,allocation_count,snapshot_digest);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_checkpoint_fixture.publication_attempts
 FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_checkpoint_fixture.publication_attempts
 FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
-- One synthetic stream/issuer. Its registryHead field uses the synthetic
-- snapshot digest as a placeholder; it is NOT the Phase 22 registry head.
CREATE FUNCTION tw_checkpoint_fixture.check_publication_submission() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $check$
DECLARE r jsonb;m jsonb;b jsonb;p jsonb;wanted jsonb;
BEGIN
 PERFORM tw_checkpoint_fixture.lock_budget();
 IF EXISTS(SELECT 1 FROM tw_checkpoint_fixture.claims WHERE id=NEW.attempt_id)
 THEN RAISE EXCEPTION 'Synthetic publication identity collision' USING errcode='23505'; END IF;
 r:=convert_from(NEW.canonical_record,'UTF8')::jsonb;
 IF jsonb_typeof(r) IS DISTINCT FROM 'array' OR jsonb_array_length(r)<>3
 OR r->>0 IS DISTINCT FROM 'checkpoint-record-v1' OR jsonb_typeof(r->1) IS DISTINCT FROM 'string'
 OR jsonb_typeof(r->2) IS DISTINCT FROM 'string' OR (r->>2)!~'^[a-f0-9]{128}$'
 THEN RAISE EXCEPTION 'Invalid synthetic record envelope' USING errcode='22023'; END IF;
 m:=(r->>1)::jsonb;
 IF jsonb_typeof(m) IS DISTINCT FROM 'array' OR jsonb_array_length(m)<>2
 OR m->>0 IS DISTINCT FROM 'checkpoint-signing-v1' OR jsonb_typeof(m->1) IS DISTINCT FROM 'object'
 THEN RAISE EXCEPTION 'Invalid synthetic signing message' USING errcode='22023'; END IF;
 b:=m->1;
 IF b IS DISTINCT FROM jsonb_build_object(
 'streamId','10000000-0000-4000-8000-000000000900','issuerId','10000000-0000-4000-8000-000000000901',
 'revision',NEW.revision,'previousDigest',NEW.previous_digest,'registryCount',NEW.allocation_count,
 'registryHead',NEW.snapshot_digest,'namespaces','[]'::jsonb,'issuedAt',NEW.issued_at,'expiresAt',NEW.expires_at)
 THEN RAISE EXCEPTION 'Synthetic signing metadata mismatch' USING errcode='22023'; END IF;
 p:=convert_from(NEW.proposal_bytes,'UTF8')::jsonb;
 wanted:=jsonb_build_array('checkpoint-publication-attempt-v1',jsonb_build_object(
 'attemptId',NEW.attempt_id::text,'streamId',b->>'streamId','issuerId',b->>'issuerId',
 'expectedRevision',NEW.revision-1,'expectedCheckpointDigest',NEW.previous_digest,
 'candidateRevision',NEW.revision,'candidateDigest',encode(sha256(NEW.canonical_record),'hex'),
 'registryCount',NEW.allocation_count,'registryHead',NEW.snapshot_digest,
 'snapshotGeneration',NEW.generation,'snapshotDigest',NEW.snapshot_digest,'issuedAt',NEW.issued_at,'expiresAt',NEW.expires_at));
 IF p IS DISTINCT FROM wanted THEN RAISE EXCEPTION 'Synthetic proposal metadata mismatch' USING errcode='22023'; END IF;
 RETURN NEW;
END $check$;
CREATE TRIGGER validate_submission BEFORE INSERT ON tw_checkpoint_fixture.publication_attempts
 FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.check_publication_submission();
CREATE FUNCTION tw_checkpoint_fixture.exclude_publication_claim_alias() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $alias$
BEGIN
 PERFORM tw_checkpoint_fixture.lock_budget();
 IF EXISTS(SELECT 1 FROM tw_checkpoint_fixture.publication_attempts WHERE attempt_id=NEW.id)
 THEN RAISE EXCEPTION 'Synthetic publication identity collision' USING errcode='23505'; END IF;
 RETURN NEW;
END $alias$;
CREATE TRIGGER exclude_publication_alias BEFORE INSERT ON tw_checkpoint_fixture.claims
 FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.exclude_publication_claim_alias();
-- Separate durable submission. Not included in the existing synthetic registry
-- digest (avoids circular candidate binding). Full publication inventory
-- preservation and real global allocation are separate future requirements.
CREATE FUNCTION tw_checkpoint_fixture.submit_publication(p_id uuid,p_proposal bytea,p_record bytea,p_revision bigint,p_previous text,p_generation bigint,p_count bigint,p_snapshot text,p_issued bigint,p_expires bigint)
 RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $submit$
DECLARE digest text;
BEGIN
 PERFORM tw_checkpoint_fixture.lock_budget();
 INSERT INTO tw_checkpoint_fixture.publication_attempts(attempt_id,proposal_bytes,canonical_record,revision,previous_digest,generation,allocation_count,snapshot_digest,issued_at,expires_at)
 VALUES(p_id,p_proposal,p_record,p_revision,p_previous,p_generation,p_count,p_snapshot,p_issued,p_expires)
 RETURNING proposal_digest INTO digest;
 RETURN digest;
END $submit$;
-- Only synthetic caller-supplied clock; no operational permission.
CREATE FUNCTION tw_checkpoint_fixture.publish_attempt(p_id uuid,p_proposal text,p_now bigint,p_fault text DEFAULT 'none')
 RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $publish$
DECLARE a tw_checkpoint_fixture.publication_attempts%rowtype;h tw_checkpoint_fixture.high_water%rowtype;s record;
BEGIN
 IF p_fault IS NULL OR p_fault NOT IN ('none','after-record') THEN RAISE EXCEPTION 'Unknown synthetic fault'; END IF;
 PERFORM tw_checkpoint_fixture.lock_budget();
 SELECT * INTO a FROM tw_checkpoint_fixture.publication_attempts WHERE attempt_id=p_id;
 IF NOT FOUND OR a.proposal_digest IS DISTINCT FROM p_proposal THEN RAISE EXCEPTION 'Synthetic publication attempt mismatch' USING errcode='42501'; END IF;
 SELECT * INTO h FROM tw_checkpoint_fixture.high_water WHERE singleton FOR UPDATE;
 IF NOT FOUND OR h.revision<>a.revision-1 OR h.record_digest<>a.previous_digest THEN RAISE EXCEPTION 'Stale synthetic checkpoint head' USING errcode='40001'; END IF;
 SELECT * INTO s FROM tw_checkpoint_fixture.read_snapshot();
 IF NOT FOUND OR s.generation<>a.generation OR s.allocation_count<>a.allocation_count OR s.snapshot_digest<>a.snapshot_digest
 THEN RAISE EXCEPTION 'Stale synthetic snapshot' USING errcode='40001'; END IF;
 IF p_now IS NULL OR p_now<a.issued_at OR p_now>=a.expires_at THEN RAISE EXCEPTION 'Synthetic publication expired or premature' USING errcode='42501'; END IF;
 INSERT INTO tw_checkpoint_fixture.checkpoints(revision,record_digest,previous_digest,generation,allocation_count,snapshot_digest,publication_attempt_id)
 VALUES(a.revision,a.record_digest,a.previous_digest,a.generation,a.allocation_count,a.snapshot_digest,a.attempt_id);
 IF p_fault='after-record' THEN RAISE EXCEPTION 'Synthetic publication fault'; END IF;
 UPDATE tw_checkpoint_fixture.high_water SET revision=a.revision,record_digest=a.record_digest
 WHERE singleton AND revision=h.revision AND record_digest=h.record_digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'Stale synthetic checkpoint head' USING errcode='40001'; END IF;
 RETURN a.revision;
END $publish$;
CREATE FUNCTION tw_checkpoint_fixture.lookup_publication(p_id uuid,p_proposal text,p_record text)
 RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $lookup$
 SELECT coalesce((SELECT encode(sha256(convert_to(format('["checkpoint-publication-committed-reference-v1","%s","%s"]',a.proposal_digest,a.record_digest),'UTF8')),'hex')
 FROM tw_checkpoint_fixture.publication_attempts a JOIN tw_checkpoint_fixture.checkpoints c ON c.publication_attempt_id=a.attempt_id
 WHERE a.attempt_id=p_id AND a.proposal_digest=p_proposal AND a.record_digest=p_record),'unknown')
$lookup$;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_checkpoint_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_checkpoint_fixture FROM PUBLIC;
COMMIT;
