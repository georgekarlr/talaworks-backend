-- Synthetic isolated checkpoint/rotation fixture only. Never application SQL.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_checkpoint_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_identity') IS NOT NULL OR to_regnamespace('tw_checkpoint_fixture') IS NOT NULL
 THEN RAISE EXCEPTION 'Fresh private PostgreSQL 16 checkpoint fixture required'; END IF;
END $guard$;
CREATE SCHEMA tw_checkpoint_fixture;
CREATE TABLE tw_checkpoint_fixture.budget(
 singleton boolean PRIMARY KEY CHECK(singleton),generation bigint NOT NULL CHECK(generation BETWEEN 0 AND 4096)
);
INSERT INTO tw_checkpoint_fixture.budget VALUES(true,0);
-- Subset of the Phase 22 registry: namespace, object, root, rotation, barrier,
-- synthetic dispatch. No actual operation, attempt, credential or provider data.
CREATE TABLE tw_checkpoint_fixture.claims(
 id uuid PRIMARY KEY,ordinal bigint NOT NULL UNIQUE CHECK(ordinal BETWEEN 1 AND 4096),
 namespace_id uuid NOT NULL,kind text NOT NULL CHECK(kind IN ('namespace','object','root','rotation','barrier','dispatch')),
 owner_id uuid,binding_digest text NOT NULL CHECK(binding_digest~'^[a-f0-9]{64}$'),
 namespace_kind text GENERATED ALWAYS AS ('namespace'::text) STORED,
 owner_kind text GENERATED ALWAYS AS (CASE WHEN kind IN ('rotation','dispatch') THEN 'root'::text ELSE NULL END) STORED,
 UNIQUE(id,kind),UNIQUE(id,namespace_id,kind),UNIQUE(id,namespace_id,kind,owner_id),
 FOREIGN KEY(namespace_id,namespace_kind) REFERENCES tw_checkpoint_fixture.claims(id,kind),
 FOREIGN KEY(owner_id,namespace_id,owner_kind) REFERENCES tw_checkpoint_fixture.claims(id,namespace_id,kind),
 CHECK((kind='namespace' AND id=namespace_id) OR (kind<>'namespace' AND id<>namespace_id)),
 CHECK((kind IN ('rotation','dispatch') AND owner_id IS NOT NULL AND owner_id<>id) OR (kind NOT IN ('rotation','dispatch') AND owner_id IS NULL))
);
CREATE UNIQUE INDEX unique_namespace_digest ON tw_checkpoint_fixture.claims(binding_digest) WHERE kind='namespace';
CREATE UNIQUE INDEX unique_physical_digest ON tw_checkpoint_fixture.claims(binding_digest) WHERE kind='object';
CREATE TABLE tw_checkpoint_fixture.rotations(
 rotation_id uuid PRIMARY KEY,namespace_id uuid NOT NULL,old_root uuid NOT NULL,new_root uuid NOT NULL,
 retire_seq bigint NOT NULL CHECK(retire_seq BETWEEN 2 AND 4095),
 register_seq bigint GENERATED ALWAYS AS (retire_seq+1) STORED,
 rotation_kind text GENERATED ALWAYS AS ('rotation'::text) STORED,
 root_kind text GENERATED ALWAYS AS ('root'::text) STORED,
 retire_kind text GENERATED ALWAYS AS ('retire'::text) STORED,
 register_kind text GENERATED ALWAYS AS ('register'::text) STORED,
 UNIQUE(rotation_id,namespace_id),
 FOREIGN KEY(rotation_id,namespace_id,rotation_kind,old_root) REFERENCES tw_checkpoint_fixture.claims(id,namespace_id,kind,owner_id),
 FOREIGN KEY(old_root,namespace_id,root_kind) REFERENCES tw_checkpoint_fixture.claims(id,namespace_id,kind),
 FOREIGN KEY(new_root,namespace_id,root_kind) REFERENCES tw_checkpoint_fixture.claims(id,namespace_id,kind),
 CHECK(old_root<>new_root)
);
CREATE TABLE tw_checkpoint_fixture.root_events(
 namespace_id uuid NOT NULL,sequence bigint NOT NULL CHECK(sequence BETWEEN 1 AND 4096),
 kind text NOT NULL CHECK(kind IN ('register','retire','barrier')),
 subject_id uuid NOT NULL,rotation_id uuid,
 subject_kind text GENERATED ALWAYS AS (CASE WHEN kind='barrier' THEN 'barrier'::text ELSE 'root'::text END) STORED,
 PRIMARY KEY(namespace_id,sequence),UNIQUE(subject_id,kind),UNIQUE(rotation_id,kind),
 UNIQUE(namespace_id,sequence,kind,subject_id,rotation_id),
 FOREIGN KEY(subject_id,namespace_id,subject_kind) REFERENCES tw_checkpoint_fixture.claims(id,namespace_id,kind),
 FOREIGN KEY(rotation_id,namespace_id) REFERENCES tw_checkpoint_fixture.rotations(rotation_id,namespace_id),
 CHECK((kind='retire' AND rotation_id IS NOT NULL) OR kind='register' OR (kind='barrier' AND rotation_id IS NULL))
);
CREATE UNIQUE INDEX one_barrier ON tw_checkpoint_fixture.root_events(namespace_id) WHERE kind='barrier';
ALTER TABLE tw_checkpoint_fixture.rotations ADD
 FOREIGN KEY(namespace_id,retire_seq,retire_kind,old_root,rotation_id)
 REFERENCES tw_checkpoint_fixture.root_events(namespace_id,sequence,kind,subject_id,rotation_id) DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE tw_checkpoint_fixture.rotations ADD
 FOREIGN KEY(namespace_id,register_seq,register_kind,new_root,rotation_id)
 REFERENCES tw_checkpoint_fixture.root_events(namespace_id,sequence,kind,subject_id,rotation_id) DEFERRABLE INITIALLY DEFERRED;
CREATE TABLE tw_checkpoint_fixture.checkpoints(
 revision bigint PRIMARY KEY CHECK(revision BETWEEN 0 AND 128),
 record_digest text NOT NULL UNIQUE CHECK(record_digest~'^[a-f0-9]{64}$'),
 previous_digest text CHECK(previous_digest~'^[a-f0-9]{64}$'),
 previous_revision bigint GENERATED ALWAYS AS (CASE WHEN revision=0 THEN NULL ELSE revision-1 END) STORED,
 generation bigint NOT NULL CHECK(generation BETWEEN 0 AND 4096),
 allocation_count bigint NOT NULL CHECK(allocation_count BETWEEN 0 AND 4096),
 snapshot_digest text NOT NULL CHECK(snapshot_digest~'^[a-f0-9]{64}$'),
 UNIQUE(revision,record_digest),
 FOREIGN KEY(previous_revision,previous_digest) REFERENCES tw_checkpoint_fixture.checkpoints(revision,record_digest),
 CHECK((revision=0 AND previous_digest IS NULL) OR (revision>0 AND previous_digest IS NOT NULL))
);
CREATE TABLE tw_checkpoint_fixture.high_water(
 singleton boolean PRIMARY KEY CHECK(singleton),revision bigint NOT NULL,record_digest text NOT NULL,
 FOREIGN KEY(revision,record_digest) REFERENCES tw_checkpoint_fixture.checkpoints(revision,record_digest)
);
CREATE FUNCTION tw_checkpoint_fixture.deny_history() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $deny$
BEGIN RAISE EXCEPTION 'Synthetic history immutable' USING errcode='42501'; END $deny$;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_checkpoint_fixture.claims FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_checkpoint_fixture.claims FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_checkpoint_fixture.rotations FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_checkpoint_fixture.rotations FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_checkpoint_fixture.root_events FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_checkpoint_fixture.root_events FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_checkpoint_fixture.checkpoints FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_checkpoint_fixture.checkpoints FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
-- All fixture mutation functions serialize under this one row. Helpers are
-- fixture-owner-only, not an access-control or production allocation API.
CREATE FUNCTION tw_checkpoint_fixture.lock_budget() RETURNS bigint LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $lock$
DECLARE g bigint;
BEGIN
 SELECT generation INTO g FROM tw_checkpoint_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic budget missing'; END IF;
 RETURN g;
END $lock$;
CREATE FUNCTION tw_checkpoint_fixture.insert_claim(p_id uuid,p_ns uuid,p_kind text,p_owner uuid,p_binding text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $claim$
DECLARE g bigint;
BEGIN
 g:=tw_checkpoint_fixture.lock_budget();
 IF g>=4096 THEN RAISE EXCEPTION 'Synthetic allocation cap' USING errcode='54000'; END IF;
 INSERT INTO tw_checkpoint_fixture.claims(id,ordinal,namespace_id,kind,owner_id,binding_digest)
 VALUES(p_id,g+1,p_ns,p_kind,p_owner,p_binding);
 UPDATE tw_checkpoint_fixture.budget SET generation=g+1 WHERE singleton;
 RETURN p_id;
END $claim$;
CREATE FUNCTION tw_checkpoint_fixture.reserve_identity(p_id uuid,p_ns uuid,p_kind text,p_binding text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $reserve$
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('namespace','object') THEN RAISE EXCEPTION 'Synthetic reservation kind' USING errcode='42501'; END IF;
 RETURN tw_checkpoint_fixture.insert_claim(p_id,p_ns,p_kind,NULL,p_binding);
END $reserve$;
CREATE FUNCTION tw_checkpoint_fixture.require_open_head(p_ns uuid,p_expected bigint) RETURNS bigint
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $head$
DECLARE seq bigint;
BEGIN
 PERFORM tw_checkpoint_fixture.lock_budget();
 IF NOT EXISTS(SELECT 1 FROM tw_checkpoint_fixture.claims WHERE id=p_ns AND kind='namespace') THEN RAISE EXCEPTION 'Synthetic namespace missing' USING errcode='42501'; END IF;
 SELECT coalesce(max(sequence),0) INTO seq FROM tw_checkpoint_fixture.root_events WHERE namespace_id=p_ns;
 IF seq IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'Stale synthetic journal head' USING errcode='40001'; END IF;
 IF EXISTS(SELECT 1 FROM tw_checkpoint_fixture.root_events WHERE namespace_id=p_ns AND kind='barrier') THEN RAISE EXCEPTION 'Synthetic namespace closed' USING errcode='42501'; END IF;
 RETURN seq;
END $head$;
CREATE FUNCTION tw_checkpoint_fixture.require_active_root(p_ns uuid,p_root uuid) RETURNS void
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $root$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_checkpoint_fixture.root_events WHERE namespace_id=p_ns AND subject_id=p_root AND kind='register')
 OR EXISTS(SELECT 1 FROM tw_checkpoint_fixture.root_events WHERE namespace_id=p_ns AND subject_id=p_root AND kind='retire')
 THEN RAISE EXCEPTION 'Synthetic root inactive' USING errcode='42501'; END IF;
END $root$;
CREATE FUNCTION tw_checkpoint_fixture.register_root(p_ns uuid,p_root uuid,p_expected bigint,p_binding text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $register$
DECLARE seq bigint;
BEGIN
 seq:=tw_checkpoint_fixture.require_open_head(p_ns,p_expected);
 PERFORM tw_checkpoint_fixture.insert_claim(p_root,p_ns,'root',NULL,p_binding);
 INSERT INTO tw_checkpoint_fixture.root_events(namespace_id,sequence,kind,subject_id,rotation_id)
 VALUES(p_ns,seq+1,'register',p_root,NULL);
 RETURN p_root;
END $register$;
CREATE FUNCTION tw_checkpoint_fixture.rotate_root(p_ns uuid,p_rotation uuid,p_old uuid,p_new uuid,p_expected bigint,p_binding text,p_fault text DEFAULT 'none')
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $rotate$
DECLARE seq bigint;
BEGIN
 IF p_fault IS NULL OR p_fault NOT IN ('none','missing-register') THEN RAISE EXCEPTION 'Unknown synthetic fault'; END IF;
 seq:=tw_checkpoint_fixture.require_open_head(p_ns,p_expected);
 PERFORM tw_checkpoint_fixture.require_active_root(p_ns,p_old);
 PERFORM tw_checkpoint_fixture.insert_claim(p_rotation,p_ns,'rotation',p_old,p_binding);
 PERFORM tw_checkpoint_fixture.insert_claim(p_new,p_ns,'root',NULL,p_binding);
 INSERT INTO tw_checkpoint_fixture.rotations(rotation_id,namespace_id,old_root,new_root,retire_seq) VALUES(p_rotation,p_ns,p_old,p_new,seq+1);
 INSERT INTO tw_checkpoint_fixture.root_events(namespace_id,sequence,kind,subject_id,rotation_id) VALUES(p_ns,seq+1,'retire',p_old,p_rotation);
 IF p_fault='none' THEN
  INSERT INTO tw_checkpoint_fixture.root_events(namespace_id,sequence,kind,subject_id,rotation_id) VALUES(p_ns,seq+2,'register',p_new,p_rotation);
 END IF;
 RETURN p_rotation;
END $rotate$;
CREATE FUNCTION tw_checkpoint_fixture.begin_barrier(p_ns uuid,p_id uuid,p_expected bigint,p_binding text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $barrier$
DECLARE seq bigint;
BEGIN
 seq:=tw_checkpoint_fixture.require_open_head(p_ns,p_expected);
 PERFORM tw_checkpoint_fixture.insert_claim(p_id,p_ns,'barrier',NULL,p_binding);
 INSERT INTO tw_checkpoint_fixture.root_events(namespace_id,sequence,kind,subject_id,rotation_id) VALUES(p_ns,seq+1,'barrier',p_id,NULL);
 RETURN p_id;
END $barrier$;
CREATE FUNCTION tw_checkpoint_fixture.record_dispatch_reference(p_ns uuid,p_id uuid,p_root uuid,p_expected bigint,p_binding text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $dispatch$
BEGIN
 PERFORM tw_checkpoint_fixture.require_open_head(p_ns,p_expected);
 PERFORM tw_checkpoint_fixture.require_active_root(p_ns,p_root);
 -- Only a synthetic immutable claim. Never a send permit or network call.
 RETURN tw_checkpoint_fixture.insert_claim(p_id,p_ns,'dispatch',p_root,p_binding);
END $dispatch$;
-- Synthetic snapshot digest, NOT the Phase 22 canonical signed manifest.
-- Single SQL statement, stable snapshot; includes exact historical rows.
CREATE FUNCTION tw_checkpoint_fixture.read_snapshot() RETURNS TABLE(generation bigint,allocation_count bigint,snapshot_digest text)
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $snapshot$
 SELECT b.generation,(SELECT count(*) FROM tw_checkpoint_fixture.claims),
 encode(sha256(convert_to(jsonb_build_array(b.generation,
  (SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.ordinal),'[]'::jsonb) FROM tw_checkpoint_fixture.claims c),
  (SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.namespace_id,e.sequence),'[]'::jsonb) FROM tw_checkpoint_fixture.root_events e),
  (SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.rotation_id),'[]'::jsonb) FROM tw_checkpoint_fixture.rotations r)
 )::text,'UTF8')),'hex')
 FROM tw_checkpoint_fixture.budget b WHERE b.singleton
$snapshot$;
INSERT INTO tw_checkpoint_fixture.checkpoints(revision,record_digest,previous_digest,generation,allocation_count,snapshot_digest)
 SELECT 0,repeat('0',64),NULL,generation,allocation_count,snapshot_digest FROM tw_checkpoint_fixture.read_snapshot();
INSERT INTO tw_checkpoint_fixture.high_water VALUES(true,0,repeat('0',64));
-- Defense in depth for this disposable fixture: the mutable pointer must
-- advance exactly one revision, and a newly inserted revision must be
-- published by transaction end. The fixture owner remains privileged.
CREATE FUNCTION tw_checkpoint_fixture.advance_high_water() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $advance$
BEGIN
 IF NEW.singleton IS DISTINCT FROM OLD.singleton OR NEW.revision<>OLD.revision+1
 OR NOT EXISTS(SELECT 1 FROM tw_checkpoint_fixture.checkpoints c
 WHERE c.revision=NEW.revision AND c.record_digest=NEW.record_digest AND c.previous_digest=OLD.record_digest)
 THEN RAISE EXCEPTION 'Synthetic high-water must advance exactly one revision' USING errcode='23514'; END IF;
 RETURN NEW;
END $advance$;
CREATE TRIGGER monotonic_head BEFORE UPDATE ON tw_checkpoint_fixture.high_water
 FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.advance_high_water();
CREATE TRIGGER no_delete_head BEFORE DELETE ON tw_checkpoint_fixture.high_water
 FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE TRIGGER no_truncate_head BEFORE TRUNCATE ON tw_checkpoint_fixture.high_water
 FOR EACH STATEMENT EXECUTE FUNCTION tw_checkpoint_fixture.deny_history();
CREATE FUNCTION tw_checkpoint_fixture.require_published_revision() RETURNS trigger LANGUAGE plpgsql
 SECURITY INVOKER SET search_path='' AS $published$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_checkpoint_fixture.high_water WHERE singleton AND revision>=NEW.revision)
 THEN RAISE EXCEPTION 'Synthetic checkpoint revision not published' USING errcode='23514'; END IF;
 RETURN NULL;
END $published$;
CREATE CONSTRAINT TRIGGER published_revision AFTER INSERT ON tw_checkpoint_fixture.checkpoints
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION tw_checkpoint_fixture.require_published_revision();
-- Candidate digest is an untrusted synthetic reference. No signing/verifying
-- occurs in this fixture. Caller must not use a returned revision as authority.
CREATE FUNCTION tw_checkpoint_fixture.publish_checkpoint(p_revision bigint,p_previous text,p_record text,p_generation bigint,p_count bigint,p_snapshot text,p_fault text DEFAULT 'none')
 RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $publish$
DECLARE h tw_checkpoint_fixture.high_water%rowtype;s record;
BEGIN
 IF p_fault IS NULL OR p_fault NOT IN ('none','after-record') THEN RAISE EXCEPTION 'Unknown synthetic fault'; END IF;
 PERFORM tw_checkpoint_fixture.lock_budget();
 SELECT * INTO h FROM tw_checkpoint_fixture.high_water WHERE singleton FOR UPDATE;
 IF NOT FOUND OR h.revision IS DISTINCT FROM p_revision OR h.record_digest IS DISTINCT FROM p_previous THEN RAISE EXCEPTION 'Stale synthetic checkpoint head' USING errcode='40001'; END IF;
 SELECT * INTO s FROM tw_checkpoint_fixture.read_snapshot();
 IF NOT FOUND OR s.generation IS DISTINCT FROM p_generation OR s.allocation_count IS DISTINCT FROM p_count OR s.snapshot_digest IS DISTINCT FROM p_snapshot THEN RAISE EXCEPTION 'Stale synthetic snapshot' USING errcode='40001'; END IF;
 INSERT INTO tw_checkpoint_fixture.checkpoints(revision,record_digest,previous_digest,generation,allocation_count,snapshot_digest)
 VALUES(h.revision+1,p_record,h.record_digest,s.generation,s.allocation_count,s.snapshot_digest);
 IF p_fault='after-record' THEN RAISE EXCEPTION 'Synthetic publication fault'; END IF;
 UPDATE tw_checkpoint_fixture.high_water SET revision=h.revision+1,record_digest=p_record WHERE singleton AND revision=h.revision AND record_digest=h.record_digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'Stale synthetic checkpoint head' USING errcode='40001'; END IF;
 RETURN h.revision+1;
END $publish$;
CREATE FUNCTION tw_checkpoint_fixture.lookup_checkpoint(p_revision bigint,p_digest text) RETURNS text
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $lookup$
 SELECT CASE WHEN EXISTS(SELECT 1 FROM tw_checkpoint_fixture.checkpoints WHERE revision=p_revision AND record_digest=p_digest)
 THEN 'committed-reference' ELSE 'unknown' END
$lookup$;
CREATE FUNCTION tw_checkpoint_fixture.lookup_rotation(p_id uuid,p_ns uuid,p_old uuid,p_new uuid) RETURNS text
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $lookup$
 SELECT CASE WHEN EXISTS(SELECT 1 FROM tw_checkpoint_fixture.rotations WHERE rotation_id=p_id AND namespace_id=p_ns AND old_root=p_old AND new_root=p_new)
 THEN 'committed-reference' ELSE 'unknown' END
$lookup$;
REVOKE ALL ON SCHEMA tw_checkpoint_fixture FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_checkpoint_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_checkpoint_fixture FROM PUBLIC;
COMMIT;
