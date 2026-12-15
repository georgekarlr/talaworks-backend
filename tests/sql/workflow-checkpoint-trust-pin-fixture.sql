-- Test-only trust reference store in a separate database of a disposable cluster.
-- No cross-database FK, publication lookup, signature authority or production roles.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_pin_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_pin_fixture') IS NOT NULL
 OR to_regnamespace('tw_signed_fixture') IS NOT NULL
 THEN RAISE EXCEPTION 'Private pin rehearsal required'; END IF;
END $guard$;
CREATE SCHEMA tw_pin_fixture;
CREATE TABLE tw_pin_fixture.anchor(
 singleton boolean PRIMARY KEY CHECK(singleton),stream_id uuid NOT NULL,issuer_id uuid NOT NULL,
 public_key text NOT NULL CHECK(public_key~'^302a300506032b6570032100[a-f0-9]{64}$'),
 genesis text NOT NULL CHECK(genesis~'^[a-f0-9]{64}$'),
 witness_id uuid NOT NULL CHECK(witness_id<>issuer_id),
 witness_key text NOT NULL CHECK(witness_key~'^302a300506032b6570032100[a-f0-9]{64}$' AND witness_key<>public_key)
);
-- Staged immutable public evidence; only a committed history reference is authoritative.
CREATE TABLE tw_pin_fixture.publication_archive(
 revision bigint PRIMARY KEY CHECK(revision BETWEEN 1 AND 128),
 bytes bytea NOT NULL CHECK(octet_length(bytes) BETWEEN 1 AND 12582912),
 digest text GENERATED ALWAYS AS (encode(sha256(bytes),'hex')) STORED,
 UNIQUE(revision,digest)
);
CREATE TABLE tw_pin_fixture.history(
 revision bigint PRIMARY KEY CHECK(revision BETWEEN 0 AND 128),
 digest text NOT NULL UNIQUE CHECK(digest~'^[a-f0-9]{64}$'),
 previous_digest text,
 proposal_digest text UNIQUE,
 archive_digest text,
 CHECK((revision=0 AND archive_digest IS NULL) OR (revision>0 AND archive_digest IS NOT NULL)),
 FOREIGN KEY(revision,archive_digest) REFERENCES tw_pin_fixture.publication_archive(revision,digest),
 witness_digest text UNIQUE CHECK(witness_digest~'^[a-f0-9]{64}$'),
 witness_bytes bytea CHECK(octet_length(witness_bytes) BETWEEN 1 AND 8192),
 CHECK((revision=0 AND witness_digest IS NULL AND witness_bytes IS NULL) OR (revision>0 AND witness_digest IS NOT NULL AND witness_bytes IS NOT NULL AND witness_digest=encode(sha256(witness_bytes),'hex'))),
 inventory_count bigint NOT NULL CHECK(inventory_count BETWEEN 0 AND 512),
 inventory_head text NOT NULL CHECK(inventory_head~'^[a-f0-9]{64}$'),
 CHECK((revision=0 AND inventory_count=0) OR (revision>0 AND inventory_count>=revision*2)),
 previous_revision bigint GENERATED ALWAYS AS (CASE WHEN revision>0 THEN revision-1 ELSE NULL END) STORED,
 UNIQUE(revision,digest),
 CHECK((revision=0 AND previous_digest IS NULL AND proposal_digest IS NULL)
 OR (revision>0 AND previous_digest IS NOT NULL AND previous_digest~'^[a-f0-9]{64}$' AND proposal_digest IS NOT NULL AND proposal_digest~'^[a-f0-9]{64}$')),
 FOREIGN KEY(previous_revision,previous_digest) REFERENCES tw_pin_fixture.history(revision,digest)
);
CREATE TABLE tw_pin_fixture.head(
 singleton boolean PRIMARY KEY CHECK(singleton),revision bigint NOT NULL,digest text NOT NULL,
 FOREIGN KEY(revision,digest) REFERENCES tw_pin_fixture.history(revision,digest)
);
CREATE FUNCTION tw_pin_fixture.deny_mutation() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $deny$
BEGIN RAISE EXCEPTION 'Immutable pin fixture' USING errcode='42501'; END $deny$;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_pin_fixture.publication_archive FOR EACH ROW EXECUTE FUNCTION tw_pin_fixture.deny_mutation();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_pin_fixture.publication_archive FOR EACH STATEMENT EXECUTE FUNCTION tw_pin_fixture.deny_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_pin_fixture.anchor FOR EACH ROW EXECUTE FUNCTION tw_pin_fixture.deny_mutation();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_pin_fixture.anchor FOR EACH STATEMENT EXECUTE FUNCTION tw_pin_fixture.deny_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_pin_fixture.history FOR EACH ROW EXECUTE FUNCTION tw_pin_fixture.deny_mutation();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_pin_fixture.history FOR EACH STATEMENT EXECUTE FUNCTION tw_pin_fixture.deny_mutation();
CREATE TRIGGER no_delete BEFORE DELETE ON tw_pin_fixture.head FOR EACH ROW EXECUTE FUNCTION tw_pin_fixture.deny_mutation();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_pin_fixture.head FOR EACH STATEMENT EXECUTE FUNCTION tw_pin_fixture.deny_mutation();

CREATE FUNCTION tw_pin_fixture.validate_head() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $validate$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.revision<>0 OR NOT EXISTS(SELECT 1 FROM tw_pin_fixture.anchor WHERE singleton AND genesis=NEW.digest)
  THEN RAISE EXCEPTION 'Invalid pin genesis' USING errcode='23514'; END IF;
 ELSIF NEW.singleton IS DISTINCT FROM OLD.singleton OR NEW.revision IS DISTINCT FROM OLD.revision+1
 OR NOT EXISTS(SELECT 1 FROM tw_pin_fixture.history WHERE revision=NEW.revision AND digest=NEW.digest AND previous_digest=OLD.digest
 AND inventory_count>(SELECT inventory_count FROM tw_pin_fixture.history WHERE revision=OLD.revision)
 AND inventory_head<>(SELECT inventory_head FROM tw_pin_fixture.history WHERE revision=OLD.revision))
 THEN RAISE EXCEPTION 'Invalid pin advance' USING errcode='23514'; END IF;
 RETURN NEW;
END $validate$;
CREATE TRIGGER validate BEFORE INSERT OR UPDATE ON tw_pin_fixture.head FOR EACH ROW EXECUTE FUNCTION tw_pin_fixture.validate_head();
CREATE FUNCTION tw_pin_fixture.require_head() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $required$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_pin_fixture.head WHERE singleton AND revision>=NEW.revision)
 OR (NEW.revision=0 AND NOT EXISTS(SELECT 1 FROM tw_pin_fixture.anchor WHERE singleton AND genesis=NEW.digest AND NEW.inventory_head=encode(sha256(convert_to(format('["checkpoint-publication-inventory-genesis-v1","%s"]',stream_id),'UTF8')),'hex')))
 THEN RAISE EXCEPTION 'Orphan pin history' USING errcode='23514'; END IF;
 RETURN NULL;
END $required$;
CREATE CONSTRAINT TRIGGER complete AFTER INSERT ON tw_pin_fixture.history DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION tw_pin_fixture.require_head();
-- Only reference CAS, not a proof that a caller actually performed TypeScript review.
CREATE FUNCTION tw_pin_fixture.advance(p_revision bigint,p_digest text,p_next_revision bigint,p_next_digest text,p_proposal text,p_count bigint,p_inventory text,p_next_count bigint,p_next_inventory text,p_witness_digest text,p_witness_bytes bytea,p_fault boolean DEFAULT false)
 RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $advance$
DECLARE h tw_pin_fixture.head%rowtype;old tw_pin_fixture.history%rowtype;archive text;
BEGIN
 SELECT * INTO h FROM tw_pin_fixture.head WHERE singleton FOR UPDATE;
 IF NOT FOUND OR h.revision IS DISTINCT FROM p_revision OR h.digest IS DISTINCT FROM p_digest
 THEN RAISE EXCEPTION 'Stale pin' USING errcode='40001'; END IF;
 SELECT * INTO STRICT old FROM tw_pin_fixture.history WHERE revision=h.revision;
 IF old.inventory_count IS DISTINCT FROM p_count OR old.inventory_head IS DISTINCT FROM p_inventory
 THEN RAISE EXCEPTION 'Stale inventory pin' USING errcode='40001'; END IF;
 IF p_next_count IS NULL OR p_next_count<old.inventory_count+2 OR p_next_count>512
 OR p_witness_digest IS NULL OR p_witness_digest!~'^[a-f0-9]{64}$'
 OR p_next_inventory IS NULL OR p_next_inventory!~'^[a-f0-9]{64}$' OR p_next_inventory=old.inventory_head
 THEN RAISE EXCEPTION 'Invalid inventory advance' USING errcode='22023'; END IF;
 IF p_next_revision IS DISTINCT FROM h.revision+1 OR p_next_revision>128
 OR p_next_digest IS NULL OR p_next_digest!~'^[a-f0-9]{64}$' OR p_next_digest=h.digest
 OR p_proposal IS NULL OR p_proposal!~'^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'Invalid next pin' USING errcode='22023'; END IF;
 SELECT digest INTO archive FROM tw_pin_fixture.publication_archive WHERE revision=p_next_revision;
 IF NOT FOUND THEN RAISE EXCEPTION 'Missing publication archive' USING errcode='23514'; END IF;
 INSERT INTO tw_pin_fixture.history(revision,digest,previous_digest,proposal_digest,inventory_count,inventory_head,witness_digest,witness_bytes,archive_digest) VALUES(p_next_revision,p_next_digest,h.digest,p_proposal,p_next_count,p_next_inventory,p_witness_digest,p_witness_bytes,archive);
 IF p_fault THEN RAISE EXCEPTION 'Synthetic pin fault'; END IF;
 UPDATE tw_pin_fixture.head SET revision=p_next_revision,digest=p_next_digest WHERE singleton AND revision=h.revision AND digest=h.digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'Stale pin' USING errcode='40001'; END IF;
 RETURN p_next_revision;
END $advance$;
REVOKE ALL ON SCHEMA tw_pin_fixture FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_pin_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_pin_fixture FROM PUBLIC;
COMMIT;
