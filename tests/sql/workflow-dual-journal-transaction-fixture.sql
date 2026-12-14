-- Synthetic transaction fixture only. Fresh private PostgreSQL 16 cluster.
-- Not a migration, complete lineage replay, quota engine, or writer authority.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_dual_fencing_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_identity') IS NOT NULL
 OR to_regnamespace('tw_dual_fixture') IS NOT NULL
 THEN RAISE EXCEPTION 'Fresh synthetic dual-journal database required';END IF;
END $guard$;
CREATE SCHEMA tw_dual_fixture;
REVOKE ALL ON SCHEMA tw_dual_fixture FROM PUBLIC;
CREATE TABLE tw_dual_fixture.budget(singleton boolean PRIMARY KEY CHECK(singleton));
INSERT INTO tw_dual_fixture.budget VALUES(true);
CREATE TABLE tw_dual_fixture.namespaces(
 namespace_digest text PRIMARY KEY CHECK(namespace_digest~'^[a-f0-9]{64}$'),
 membership_revision bigint NOT NULL CHECK(membership_revision>0),
 UNIQUE(namespace_digest,membership_revision)
);
CREATE TABLE tw_dual_fixture.meter(
 namespace_digest text PRIMARY KEY REFERENCES tw_dual_fixture.namespaces(namespace_digest),
 units bigint NOT NULL DEFAULT 0 CHECK(units>=0)
);
CREATE TABLE tw_dual_fixture.objects(
 object_id uuid PRIMARY KEY,org_id uuid NOT NULL,
 namespace_digest text NOT NULL REFERENCES tw_dual_fixture.namespaces(namespace_digest),
 physical_digest text NOT NULL UNIQUE CHECK(physical_digest~'^[a-f0-9]{64}$'),
 UNIQUE(object_id,org_id,namespace_digest)
);
CREATE TABLE tw_dual_fixture.operations(
 operation_id uuid PRIMARY KEY,object_id uuid NOT NULL,org_id uuid NOT NULL,namespace_digest text NOT NULL,
 request_digest text NOT NULL CHECK(request_digest~'^[a-f0-9]{64}$'),
 UNIQUE(operation_id,object_id,org_id,namespace_digest,request_digest),
 FOREIGN KEY(object_id,org_id,namespace_digest) REFERENCES tw_dual_fixture.objects(object_id,org_id,namespace_digest)
);
-- Shared immutable logical commit identity; namespace order is the fixture's
-- chronology, not a real server commit timestamp or authorization receipt.
CREATE TABLE tw_dual_fixture.commits(
 commit_id uuid PRIMARY KEY,namespace_digest text NOT NULL,membership_revision bigint NOT NULL,
 namespace_sequence bigint NOT NULL CHECK(namespace_sequence>0),namespace_epoch integer NOT NULL CHECK(namespace_epoch IN (1,2)),
 kind text NOT NULL CHECK(kind IN ('admit','dispatch','uncertain','begin-barrier')),
 object_id uuid,org_id uuid,object_sequence bigint CHECK(object_sequence>0),object_epoch integer CHECK(object_epoch=1),
 operation_id uuid,request_digest text,barrier_id uuid UNIQUE,
 paired_commit_id uuid GENERATED ALWAYS AS (CASE WHEN object_id IS NOT NULL THEN commit_id END) STORED,
 UNIQUE(namespace_digest,namespace_sequence),UNIQUE(object_id,object_sequence),UNIQUE(operation_id,kind),
 UNIQUE(commit_id,namespace_digest,namespace_sequence),UNIQUE(commit_id,object_id,object_sequence),
 FOREIGN KEY(namespace_digest,membership_revision) REFERENCES tw_dual_fixture.namespaces(namespace_digest,membership_revision),
 FOREIGN KEY(operation_id,object_id,org_id,namespace_digest,request_digest)
  REFERENCES tw_dual_fixture.operations(operation_id,object_id,org_id,namespace_digest,request_digest),
 CHECK((kind='begin-barrier' AND namespace_epoch=1 AND barrier_id IS NOT NULL AND object_id IS NULL AND org_id IS NULL
  AND object_sequence IS NULL AND object_epoch IS NULL AND operation_id IS NULL AND request_digest IS NULL)
 OR (kind IN ('admit','dispatch','uncertain') AND (kind='uncertain' OR namespace_epoch=1) AND barrier_id IS NULL
  AND object_id IS NOT NULL AND org_id IS NOT NULL AND object_sequence IS NOT NULL AND object_epoch IS NOT NULL
  AND operation_id IS NOT NULL AND request_digest IS NOT NULL))
);
CREATE UNIQUE INDEX one_barrier ON tw_dual_fixture.commits(namespace_digest) WHERE kind='begin-barrier';
-- Event projections reference the exact canonical commit, not separately
-- supplied operation fields. Both sides are required at transaction commit.
CREATE TABLE tw_dual_fixture.namespace_events(
 commit_id uuid PRIMARY KEY,namespace_digest text NOT NULL,sequence bigint NOT NULL,
 FOREIGN KEY(commit_id,namespace_digest,sequence) REFERENCES tw_dual_fixture.commits(commit_id,namespace_digest,namespace_sequence)
);
CREATE TABLE tw_dual_fixture.object_events(
 commit_id uuid PRIMARY KEY,object_id uuid NOT NULL,sequence bigint NOT NULL,
 FOREIGN KEY(commit_id,object_id,sequence) REFERENCES tw_dual_fixture.commits(commit_id,object_id,object_sequence)
);
ALTER TABLE tw_dual_fixture.commits ADD CONSTRAINT namespace_event_required
 FOREIGN KEY(commit_id) REFERENCES tw_dual_fixture.namespace_events(commit_id) DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE tw_dual_fixture.commits ADD CONSTRAINT object_event_required
 FOREIGN KEY(paired_commit_id) REFERENCES tw_dual_fixture.object_events(commit_id) DEFERRABLE INITIALLY DEFERRED;
CREATE FUNCTION tw_dual_fixture.deny_history() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $immutable$
BEGIN RAISE EXCEPTION 'Synthetic history immutable' USING errcode='42501';END $immutable$;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.namespaces FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.namespaces FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.objects FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.objects FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.operations FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.operations FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.commits FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.commits FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.namespace_events FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.namespace_events FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.object_events FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.object_events FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
-- Intentionally narrow synthetic append. A real adapter must separately
-- authenticate membership, roots/tokens, session, complete histories, actors,
-- and evidence; here we only rehearse the dual-journal transaction boundary.
-- p_fault deliberately omits an event to exercise deferred FK rollback.
CREATE FUNCTION tw_dual_fixture.append_pair(p_namespace text,p_revision bigint,p_nseq bigint,p_nepoch integer,
 p_object uuid,p_org uuid,p_physical text,p_oseq bigint,p_kind text,p_operation uuid,p_digest text,p_commit uuid,p_barrier uuid,
 p_fault text DEFAULT 'none') RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $append$
DECLARE n tw_dual_fixture.namespaces%rowtype; o tw_dual_fixture.objects%rowtype;
 nh bigint;oh bigint;nc bigint;oc bigint;ne integer;prior text;delta bigint:=2;
BEGIN
 IF p_namespace IS NULL OR p_namespace!~'^[a-f0-9]{64}$' OR p_revision IS NULL OR p_revision<=0
 OR p_nseq IS NULL OR p_nseq<0 OR p_nepoch IS NULL OR p_nepoch NOT IN (1,2)
 OR p_kind IS NULL OR p_kind NOT IN ('admit','dispatch','uncertain','begin-barrier')
 OR p_commit IS NULL OR p_fault IS NULL OR p_fault NOT IN ('none','missing-namespace','missing-object')
 THEN RAISE EXCEPTION 'Invalid synthetic pair' USING errcode='22023';END IF;
 IF p_kind='begin-barrier' THEN
  IF p_object IS NOT NULL OR p_org IS NOT NULL OR p_physical IS NOT NULL OR p_oseq IS NOT NULL OR p_operation IS NOT NULL OR p_digest IS NOT NULL OR p_barrier IS NULL OR p_fault<>'none'
  THEN RAISE EXCEPTION 'Invalid synthetic barrier' USING errcode='22023';END IF;
 ELSE
  IF p_object IS NULL OR p_org IS NULL OR p_physical IS NULL OR p_physical!~'^[a-f0-9]{64}$' OR p_oseq IS NULL OR p_oseq<0
  OR p_operation IS NULL OR p_digest IS NULL OR p_digest!~'^[a-f0-9]{64}$' OR p_barrier IS NOT NULL
  THEN RAISE EXCEPTION 'Invalid synthetic writer' USING errcode='22023';END IF;
 END IF;
 -- Conservative lock order. No provider or network call.
 PERFORM 1 FROM tw_dual_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic budget missing';END IF;
 SELECT * INTO n FROM tw_dual_fixture.namespaces WHERE namespace_digest=p_namespace FOR UPDATE;
 IF NOT FOUND OR n.membership_revision IS DISTINCT FROM p_revision
 THEN RAISE EXCEPTION 'Synthetic membership mismatch' USING errcode='42501';END IF;
 IF p_kind<>'begin-barrier' THEN
  SELECT * INTO o FROM tw_dual_fixture.objects WHERE object_id=p_object FOR UPDATE;
  IF NOT FOUND OR o.namespace_digest IS DISTINCT FROM p_namespace OR o.org_id IS DISTINCT FROM p_org OR o.physical_digest IS DISTINCT FROM p_physical
  THEN RAISE EXCEPTION 'Synthetic object mismatch' USING errcode='42501';END IF;
 END IF;
 SELECT count(*),coalesce(max(namespace_sequence),0),
  CASE WHEN count(*) FILTER(WHERE kind='begin-barrier')=0 THEN 1 ELSE 2 END
 INTO nc,nh,ne FROM tw_dual_fixture.commits WHERE namespace_digest=p_namespace;
 IF nc<>nh OR nh>=4096 OR p_nseq<>nh OR p_nepoch<>ne
 THEN RAISE EXCEPTION 'Stale dual fixture head' USING errcode='40001';END IF;
 IF p_kind<>'begin-barrier' THEN
  SELECT count(*),coalesce(max(object_sequence),0) INTO oc,oh FROM tw_dual_fixture.commits WHERE object_id=p_object;
  IF oc<>oh OR oh>=4096 OR p_oseq<>oh THEN RAISE EXCEPTION 'Stale dual fixture head' USING errcode='40001';END IF;
 END IF;
 IF p_kind IN ('admit','dispatch','begin-barrier') AND ne<>1
 THEN RAISE EXCEPTION 'Synthetic namespace barrier closed admission' USING errcode='42501';END IF;
 IF p_kind='admit' THEN
  INSERT INTO tw_dual_fixture.operations VALUES(p_operation,p_object,p_org,p_namespace,p_digest);
  delta:=delta+1;
 ELSIF p_kind<>'begin-barrier' THEN
  PERFORM 1 FROM tw_dual_fixture.operations WHERE operation_id=p_operation AND object_id=p_object AND org_id=p_org AND namespace_digest=p_namespace AND request_digest=p_digest;
  IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic operation mismatch' USING errcode='42501';END IF;
  SELECT kind INTO prior FROM tw_dual_fixture.commits WHERE operation_id=p_operation ORDER BY namespace_sequence DESC LIMIT 1;
  IF prior IS DISTINCT FROM (CASE WHEN p_kind='dispatch' THEN 'admit' ELSE 'dispatch' END)
  THEN RAISE EXCEPTION 'Synthetic transition denied' USING errcode='42501';END IF;
 END IF;
 INSERT INTO tw_dual_fixture.commits(commit_id,namespace_digest,membership_revision,namespace_sequence,namespace_epoch,kind,object_id,org_id,object_sequence,object_epoch,operation_id,request_digest,barrier_id)
 VALUES(p_commit,p_namespace,p_revision,nh+1,ne,p_kind,p_object,p_org,CASE WHEN p_object IS NOT NULL THEN oh+1 END,CASE WHEN p_object IS NOT NULL THEN 1 END,p_operation,p_digest,p_barrier);
 IF p_fault<>'missing-namespace' THEN INSERT INTO tw_dual_fixture.namespace_events VALUES(p_commit,p_namespace,nh+1);END IF;
 IF p_object IS NOT NULL THEN
  delta:=delta+1;
  IF p_fault<>'missing-object' THEN INSERT INTO tw_dual_fixture.object_events VALUES(p_commit,p_object,oh+1);END IF;
 END IF;
 -- Synthetic units count planned rows; rollback must undo this update even
 -- when a missing projection is rejected only at COMMIT.
 UPDATE tw_dual_fixture.meter SET units=units+delta WHERE namespace_digest=p_namespace;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic meter missing';END IF;
 RETURN p_commit;
END $append$;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_dual_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_dual_fixture FROM PUBLIC;
INSERT INTO tw_dual_fixture.namespaces VALUES(repeat('a',64),1),(repeat('b',64),1);
INSERT INTO tw_dual_fixture.meter(namespace_digest) SELECT namespace_digest FROM tw_dual_fixture.namespaces;
INSERT INTO tw_dual_fixture.objects VALUES
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',repeat('a',64),repeat('c',64)),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002',repeat('a',64),repeat('d',64)),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002',repeat('b',64),repeat('e',64));
COMMIT;
