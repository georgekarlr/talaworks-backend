-- Separate synthetic signed-history stream in existing disposable private cluster.
-- PostgreSQL checks byte digests and bound metadata, NOT Ed25519 authenticity.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_checkpoint_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_identity') IS NOT NULL
 OR to_regnamespace('tw_signed_fixture') IS NOT NULL
 OR to_regclass('tw_checkpoint_fixture.publication_attempts') IS NULL
 THEN RAISE EXCEPTION 'Private signed rehearsal required'; END IF;
END $guard$;
CREATE SCHEMA tw_signed_fixture;
CREATE TABLE tw_signed_fixture.anchor(
 singleton boolean PRIMARY KEY CHECK(singleton),stream_id uuid NOT NULL,issuer_id uuid NOT NULL,
 public_key text NOT NULL CHECK(public_key~'^302a300506032b6570032100[a-f0-9]{64}$'),
 genesis text NOT NULL CHECK(genesis~'^[a-f0-9]{64}$'),
 registry_count bigint NOT NULL CHECK(registry_count BETWEEN 1 AND 4096),
 registry_head text NOT NULL CHECK(registry_head~'^[a-f0-9]{64}$'),
 snapshot_digest text NOT NULL CHECK(snapshot_digest~'^[a-f0-9]{64}$'),
 generation bigint NOT NULL CHECK(generation=1)
);
-- Immutable materialized generations, registered under the anchor lock.
-- SQL binds exact bytes and digest; TypeScript replays the full joined review.
CREATE TABLE tw_signed_fixture.snapshots(
 generation bigint PRIMARY KEY CHECK(generation BETWEEN 1 AND 128),
 registry_count bigint NOT NULL CHECK(registry_count BETWEEN 1 AND 4096),
 registry_head text NOT NULL CHECK(registry_head~'^[a-f0-9]{64}$'),
 snapshot_digest text NOT NULL CHECK(snapshot_digest~'^[a-f0-9]{64}$'),
 snapshot_bytes bytea NOT NULL CHECK(octet_length(snapshot_bytes) BETWEEN 1 AND 8388608),
 CHECK(snapshot_digest=encode(sha256(snapshot_bytes),'hex')),
 UNIQUE(generation,registry_count,registry_head,snapshot_digest)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_signed_fixture.snapshots FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_signed_fixture.snapshots FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TABLE tw_signed_fixture.attempts(
 attempt_id uuid PRIMARY KEY,proposal_bytes bytea NOT NULL CHECK(octet_length(proposal_bytes) BETWEEN 1 AND 8192),
 canonical_record bytea NOT NULL CHECK(octet_length(canonical_record) BETWEEN 1 AND 1048576),
 proposal_digest text GENERATED ALWAYS AS (encode(sha256(proposal_bytes),'hex')) STORED UNIQUE,
 record_digest text GENERATED ALWAYS AS (encode(sha256(canonical_record),'hex')) STORED,
 issued_at bigint NOT NULL CHECK(issued_at>0),expires_at bigint NOT NULL CHECK(expires_at>issued_at AND expires_at-issued_at<=30000),
 revision bigint NOT NULL CHECK(revision BETWEEN 1 AND 128),
 previous_digest text NOT NULL CHECK(previous_digest~'^[a-f0-9]{64}$'),
 generation bigint NOT NULL REFERENCES tw_signed_fixture.snapshots(generation),
 UNIQUE(attempt_id,revision,record_digest,previous_digest,generation)
);
CREATE TABLE tw_signed_fixture.records(
 revision bigint PRIMARY KEY CHECK(revision BETWEEN 1 AND 128),attempt_id uuid NOT NULL UNIQUE,record_digest text NOT NULL UNIQUE,
 previous_digest text NOT NULL, generation bigint NOT NULL,
 previous_revision bigint GENERATED ALWAYS AS (CASE WHEN revision=1 THEN NULL ELSE revision-1 END) STORED,
 UNIQUE(revision,record_digest),
 FOREIGN KEY(previous_revision,previous_digest) REFERENCES tw_signed_fixture.records(revision,record_digest),
 FOREIGN KEY(attempt_id,revision,record_digest,previous_digest,generation) REFERENCES tw_signed_fixture.attempts(attempt_id,revision,record_digest,previous_digest,generation)
);
CREATE TABLE tw_signed_fixture.head(
 singleton boolean PRIMARY KEY CHECK(singleton),revision bigint NOT NULL CHECK(revision BETWEEN 0 AND 128),record_digest text NOT NULL CHECK(record_digest~'^[a-f0-9]{64}$')
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_signed_fixture.anchor FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_signed_fixture.attempts FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_signed_fixture.records FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_signed_fixture.anchor FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_signed_fixture.attempts FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_signed_fixture.records FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_delete BEFORE DELETE ON tw_signed_fixture.head FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_signed_fixture.head FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE FUNCTION tw_signed_fixture.register_snapshot(p_generation bigint,p_count bigint,p_head text,p_digest text,p_bytes bytea) RETURNS bigint LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $snapshot$
DECLARE a tw_signed_fixture.anchor%rowtype;old tw_signed_fixture.snapshots%rowtype;h tw_signed_fixture.head%rowtype;
BEGIN
 SELECT * INTO a FROM tw_signed_fixture.anchor WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Signed fixture anchor absent' USING errcode='42501'; END IF;
 SELECT * INTO h FROM tw_signed_fixture.head WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Signed fixture head absent' USING errcode='42501'; END IF;
 SELECT * INTO old FROM tw_signed_fixture.snapshots ORDER BY generation DESC LIMIT 1;
 IF NOT FOUND THEN
  IF p_generation IS DISTINCT FROM a.generation OR p_count IS DISTINCT FROM a.registry_count OR p_head IS DISTINCT FROM a.registry_head OR p_digest IS DISTINCT FROM a.snapshot_digest OR h.revision<>0
  THEN RAISE EXCEPTION 'Invalid signed genesis snapshot' USING errcode='40001'; END IF;
 ELSIF p_generation IS DISTINCT FROM old.generation+1 OR h.revision<>old.generation OR p_count<=old.registry_count
 OR p_head IS NOT DISTINCT FROM old.registry_head OR p_digest IS NOT DISTINCT FROM old.snapshot_digest
 THEN RAISE EXCEPTION 'Stale signed snapshot generation' USING errcode='40001'; END IF;
 INSERT INTO tw_signed_fixture.snapshots VALUES(p_generation,p_count,p_head,p_digest,p_bytes);
 RETURN p_generation;
END $snapshot$;
CREATE FUNCTION tw_signed_fixture.validate_attempt() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $validate$
DECLARE a tw_signed_fixture.anchor%rowtype;h tw_signed_fixture.head%rowtype;s tw_signed_fixture.snapshots%rowtype;r jsonb;m jsonb;b jsonb;p jsonb;
BEGIN
 SELECT * INTO a FROM tw_signed_fixture.anchor WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Signed fixture anchor absent' USING errcode='42501'; END IF;
 SELECT * INTO h FROM tw_signed_fixture.head WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Signed fixture head absent' USING errcode='42501'; END IF;
 SELECT * INTO s FROM tw_signed_fixture.snapshots ORDER BY generation DESC LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'Signed fixture snapshot absent' USING errcode='42501'; END IF;
 NEW.revision:=h.revision+1;NEW.previous_digest:=h.record_digest;NEW.generation:=s.generation;
 r:=convert_from(NEW.canonical_record,'UTF8')::jsonb;
 IF jsonb_typeof(r) IS DISTINCT FROM 'array' OR jsonb_array_length(r)<>3 OR r->>0 IS DISTINCT FROM 'checkpoint-record-v1'
 OR jsonb_typeof(r->1) IS DISTINCT FROM 'string' OR jsonb_typeof(r->2) IS DISTINCT FROM 'string' OR (r->>2)!~'^[a-f0-9]{128}$'
 THEN RAISE EXCEPTION 'Invalid signed fixture record' USING errcode='22023'; END IF;
 m:=(r->>1)::jsonb;
 IF jsonb_typeof(m) IS DISTINCT FROM 'array' OR jsonb_array_length(m)<>2 OR m->>0 IS DISTINCT FROM 'checkpoint-signing-v1'
 OR jsonb_typeof(m->1) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid signing envelope' USING errcode='22023'; END IF;
 b:=m->1;
 IF jsonb_typeof(b->'namespaces') IS DISTINCT FROM 'array' OR jsonb_array_length(b->'namespaces')<1
 OR b IS DISTINCT FROM jsonb_build_object('streamId',a.stream_id::text,'issuerId',a.issuer_id::text,'revision',NEW.revision,
 'previousDigest',NEW.previous_digest,'registryCount',s.registry_count,'registryHead',s.registry_head,
 'namespaces',b->'namespaces','issuedAt',NEW.issued_at,'expiresAt',NEW.expires_at)
 THEN RAISE EXCEPTION 'Signed fixture metadata mismatch' USING errcode='22023'; END IF;
 p:=convert_from(NEW.proposal_bytes,'UTF8')::jsonb;
 IF p IS DISTINCT FROM jsonb_build_array('checkpoint-publication-attempt-v1',jsonb_build_object(
 'attemptId',NEW.attempt_id::text,'streamId',a.stream_id::text,'issuerId',a.issuer_id::text,
 'expectedRevision',h.revision,'expectedCheckpointDigest',NEW.previous_digest,'candidateRevision',NEW.revision,
 'candidateDigest',encode(sha256(NEW.canonical_record),'hex'),'registryCount',s.registry_count,'registryHead',s.registry_head,
 'snapshotGeneration',s.generation,'snapshotDigest',s.snapshot_digest,'issuedAt',NEW.issued_at,'expiresAt',NEW.expires_at))
 THEN RAISE EXCEPTION 'Signed fixture proposal mismatch' USING errcode='22023'; END IF;
 RETURN NEW;
END $validate$;
CREATE TRIGGER validate BEFORE INSERT ON tw_signed_fixture.attempts FOR EACH ROW EXECUTE FUNCTION tw_signed_fixture.validate_attempt();
CREATE FUNCTION tw_signed_fixture.advance_head() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $advance$
BEGIN
 IF NEW.revision<>OLD.revision+1 OR NEW.singleton IS DISTINCT FROM OLD.singleton
 OR NOT EXISTS(SELECT 1 FROM tw_signed_fixture.records WHERE revision=NEW.revision AND record_digest=NEW.record_digest AND previous_digest=OLD.record_digest)
 THEN RAISE EXCEPTION 'Invalid signed fixture advance' USING errcode='23514'; END IF;
 RETURN NEW;
END $advance$;
CREATE TRIGGER advance BEFORE UPDATE ON tw_signed_fixture.head FOR EACH ROW EXECUTE FUNCTION tw_signed_fixture.advance_head();
CREATE FUNCTION tw_signed_fixture.require_head() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $required$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_signed_fixture.head WHERE singleton AND revision>=NEW.revision)
 THEN RAISE EXCEPTION 'Signed fixture orphan record' USING errcode='23514'; END IF;
 RETURN NULL;
END $required$;
CREATE CONSTRAINT TRIGGER published AFTER INSERT ON tw_signed_fixture.records DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION tw_signed_fixture.require_head();
CREATE FUNCTION tw_signed_fixture.publish(p_id uuid,p_proposal text,p_now bigint,p_fault boolean DEFAULT false)
 RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $publish$
DECLARE a tw_signed_fixture.anchor%rowtype;h tw_signed_fixture.head%rowtype;s tw_signed_fixture.attempts%rowtype;
BEGIN
 SELECT * INTO a FROM tw_signed_fixture.anchor WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Signed fixture anchor absent' USING errcode='42501'; END IF;
 SELECT * INTO s FROM tw_signed_fixture.attempts WHERE attempt_id=p_id;
 IF NOT FOUND OR s.proposal_digest IS DISTINCT FROM p_proposal THEN RAISE EXCEPTION 'Signed fixture attempt mismatch' USING errcode='42501'; END IF;
 SELECT * INTO h FROM tw_signed_fixture.head WHERE singleton FOR UPDATE;
 IF NOT FOUND OR h.revision<>s.revision-1 OR h.record_digest<>s.previous_digest THEN RAISE EXCEPTION 'Stale signed fixture head' USING errcode='40001'; END IF;
 IF s.generation IS DISTINCT FROM (SELECT max(generation) FROM tw_signed_fixture.snapshots) THEN RAISE EXCEPTION 'Stale signed fixture snapshot' USING errcode='40001'; END IF;
 IF p_now IS NULL OR p_now<s.issued_at OR p_now>=s.expires_at THEN RAISE EXCEPTION 'Signed fixture expiry' USING errcode='42501'; END IF;
 INSERT INTO tw_signed_fixture.records(revision,attempt_id,record_digest,previous_digest,generation) VALUES(s.revision,s.attempt_id,s.record_digest,s.previous_digest,s.generation);
 IF p_fault THEN RAISE EXCEPTION 'Synthetic signed publication fault'; END IF;
 UPDATE tw_signed_fixture.head SET revision=s.revision,record_digest=s.record_digest WHERE singleton AND revision=h.revision AND record_digest=h.record_digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'Stale signed fixture head' USING errcode='40001'; END IF;
 RETURN s.revision;
END $publish$;
CREATE FUNCTION tw_signed_fixture.lookup(p_id uuid,p_proposal text,p_record text) RETURNS text LANGUAGE sql STABLE
 SECURITY INVOKER SET search_path='' AS $lookup$
 SELECT coalesce((SELECT encode(sha256(convert_to(format('["checkpoint-publication-committed-reference-v1","%s","%s"]',a.proposal_digest,a.record_digest),'UTF8')),'hex')
 FROM tw_signed_fixture.attempts a JOIN tw_signed_fixture.records r ON r.attempt_id=a.attempt_id
 WHERE a.attempt_id=p_id AND a.proposal_digest=p_proposal AND a.record_digest=p_record),'unknown')
$lookup$;
-- Phase 40: immutable transaction-bound publication inventory.
ALTER TABLE tw_signed_fixture.attempts ADD UNIQUE(attempt_id,revision,proposal_digest,record_digest);
CREATE TABLE tw_signed_fixture.inventory(
 ordinal bigint PRIMARY KEY CHECK(ordinal BETWEEN 1 AND 512),
 previous_digest text NOT NULL CHECK(previous_digest~'^[a-f0-9]{64}
REVOKE ALL ON ALL TABLES IN SCHEMA tw_signed_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_signed_fixture FROM PUBLIC;
COMMIT;
),
 event_digest text NOT NULL UNIQUE CHECK(event_digest~'^[a-f0-9]{64}
REVOKE ALL ON ALL TABLES IN SCHEMA tw_signed_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_signed_fixture FROM PUBLIC;
COMMIT;
),
 kind text NOT NULL CHECK(kind IN ('submitted','committed')),
 attempt_id uuid NOT NULL,proposal_digest text NOT NULL,record_digest text NOT NULL,revision bigint NOT NULL,
 UNIQUE(kind,attempt_id),
 FOREIGN KEY(attempt_id,revision,proposal_digest,record_digest) REFERENCES tw_signed_fixture.attempts(attempt_id,revision,proposal_digest,record_digest)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_signed_fixture.inventory FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_signed_fixture.inventory FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE FUNCTION tw_signed_fixture.validate_inventory() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $inventory$
DECLARE a tw_signed_fixture.anchor%rowtype;tail tw_signed_fixture.inventory%rowtype;committed bigint;
BEGIN
 SELECT * INTO a FROM tw_signed_fixture.anchor WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Signed fixture anchor absent' USING errcode='42501'; END IF;
 SELECT * INTO tail FROM tw_signed_fixture.inventory ORDER BY ordinal DESC LIMIT 1;
 NEW.ordinal:=coalesce(tail.ordinal,0)+1;
 NEW.previous_digest:=coalesce(tail.event_digest,encode(sha256(convert_to(format('["checkpoint-publication-inventory-genesis-v1","%s"]',a.stream_id),'UTF8')),'hex'));
 SELECT count(*) INTO committed FROM tw_signed_fixture.inventory WHERE kind='committed';
 IF NEW.revision IS DISTINCT FROM committed+1 OR NEW.kind NOT IN ('submitted','committed')
 OR (NEW.kind='committed' AND (NOT EXISTS(SELECT 1 FROM tw_signed_fixture.inventory i WHERE i.kind='submitted' AND i.attempt_id=NEW.attempt_id)
 OR NOT EXISTS(SELECT 1 FROM tw_signed_fixture.records r WHERE r.attempt_id=NEW.attempt_id AND r.revision=NEW.revision AND r.record_digest=NEW.record_digest)))
 THEN RAISE EXCEPTION 'Invalid inventory transition' USING errcode='23514'; END IF;
 NEW.event_digest:=encode(sha256(convert_to(format('["checkpoint-publication-inventory-step-v1","%s",%s,"%s","%s","%s","%s","%s",%s]',a.stream_id,NEW.ordinal,NEW.previous_digest,NEW.kind,NEW.attempt_id,NEW.proposal_digest,NEW.record_digest,NEW.revision),'UTF8')),'hex');
 RETURN NEW;
END $inventory$;
CREATE TRIGGER validate BEFORE INSERT ON tw_signed_fixture.inventory FOR EACH ROW EXECUTE FUNCTION tw_signed_fixture.validate_inventory();
CREATE FUNCTION tw_signed_fixture.capture_inventory() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $capture$
DECLARE s tw_signed_fixture.attempts%rowtype;
BEGIN
 SELECT * INTO STRICT s FROM tw_signed_fixture.attempts WHERE attempt_id=NEW.attempt_id;
 INSERT INTO tw_signed_fixture.inventory(kind,attempt_id,proposal_digest,record_digest,revision)
 VALUES(CASE WHEN TG_TABLE_NAME='attempts' THEN 'submitted' ELSE 'committed' END,s.attempt_id,s.proposal_digest,s.record_digest,s.revision);
 RETURN NEW;
END $capture$;
CREATE TRIGGER inventory AFTER INSERT ON tw_signed_fixture.attempts FOR EACH ROW EXECUTE FUNCTION tw_signed_fixture.capture_inventory();
CREATE TRIGGER inventory AFTER INSERT ON tw_signed_fixture.records FOR EACH ROW EXECUTE FUNCTION tw_signed_fixture.capture_inventory();
CREATE FUNCTION tw_signed_fixture.read_inventory() RETURNS jsonb LANGUAGE sql STABLE
 SECURITY INVOKER SET search_path='' AS $read_inventory$
 SELECT jsonb_build_object(
 'events',coalesce((SELECT jsonb_agg(jsonb_build_object('ordinal',ordinal,'previousDigest',previous_digest,'eventDigest',event_digest,'kind',kind,'attemptId',attempt_id,'proposalDigest',proposal_digest,'recordDigest',record_digest,'revision',revision) ORDER BY ordinal) FROM tw_signed_fixture.inventory),'[]'::jsonb),
 'attempts',coalesce((SELECT jsonb_agg(jsonb_build_object('attemptId',attempt_id,'proposalDigest',proposal_digest,'recordDigest',record_digest,'revision',revision) ORDER BY attempt_id) FROM tw_signed_fixture.attempts),'[]'::jsonb),
 'records',coalesce((SELECT jsonb_agg(jsonb_build_object('attemptId',r.attempt_id,'proposalDigest',a.proposal_digest,'recordDigest',r.record_digest,'revision',r.revision) ORDER BY r.attempt_id) FROM tw_signed_fixture.records r JOIN tw_signed_fixture.attempts a ON a.attempt_id=r.attempt_id),'[]'::jsonb))
$read_inventory$;
REVOKE ALL ON SCHEMA tw_signed_fixture FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_signed_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_signed_fixture FROM PUBLIC;
COMMIT;
