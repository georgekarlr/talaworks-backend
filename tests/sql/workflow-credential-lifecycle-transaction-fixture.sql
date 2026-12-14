-- Fresh synthetic PostgreSQL 16 credential lifecycle fixture ONLY.
-- No raw credentials, live provider calls, application tables or authority.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_lineage_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_identity') IS NOT NULL
 OR to_regnamespace('tw_lineage_fixture') IS NOT NULL
 THEN RAISE EXCEPTION 'Fresh synthetic lineage database required';END IF;
END $guard$;
CREATE SCHEMA tw_lineage_fixture;
REVOKE ALL ON SCHEMA tw_lineage_fixture FROM PUBLIC;
CREATE TABLE tw_lineage_fixture.budget(singleton boolean PRIMARY KEY CHECK(singleton));
INSERT INTO tw_lineage_fixture.budget VALUES(true);
CREATE TABLE tw_lineage_fixture.namespaces(
 namespace_digest text PRIMARY KEY CHECK(namespace_digest~'^[a-f0-9]{64}$'),
 coverage_digest text NOT NULL UNIQUE CHECK(coverage_digest~'^[a-f0-9]{64}$')
);
CREATE TABLE tw_lineage_fixture.meter(namespace_digest text PRIMARY KEY REFERENCES tw_lineage_fixture.namespaces(namespace_digest),
 units bigint NOT NULL DEFAULT 0 CHECK(units>=0));
CREATE TABLE tw_lineage_fixture.objects(object_id uuid PRIMARY KEY,namespace_digest text NOT NULL REFERENCES tw_lineage_fixture.namespaces(namespace_digest),
 UNIQUE(object_id,namespace_digest));
-- Narrow transfer-only lineage: root, account, bucket token, writer.
CREATE TABLE tw_lineage_fixture.nodes(
 record_id uuid PRIMARY KEY,namespace_digest text NOT NULL REFERENCES tw_lineage_fixture.namespaces(namespace_digest),
 kind text NOT NULL CHECK(kind IN ('key','account','bucket-upload','writer')),
 parent_id uuid,parent_kind text,request_digest text,object_id uuid,
 UNIQUE(record_id,namespace_digest,kind),UNIQUE(record_id,namespace_digest,request_digest),UNIQUE(record_id,namespace_digest),
 FOREIGN KEY(parent_id,namespace_digest,parent_kind) REFERENCES tw_lineage_fixture.nodes(record_id,namespace_digest,kind),
 FOREIGN KEY(object_id,namespace_digest) REFERENCES tw_lineage_fixture.objects(object_id,namespace_digest),
 CHECK(parent_id IS NULL OR parent_id<>record_id),
 CHECK(request_digest IS NULL OR request_digest~'^[a-f0-9]{64}$'),
 CHECK((kind='key' AND parent_id IS NULL AND parent_kind IS NULL AND request_digest IS NULL AND object_id IS NULL)
 OR (kind<>'key' AND parent_id IS NOT NULL AND parent_kind IS NOT NULL AND request_digest IS NOT NULL
 AND ((kind='account' AND parent_kind='key' AND object_id IS NULL)
 OR (kind='bucket-upload' AND parent_kind='account' AND object_id IS NULL)
 OR (kind='writer' AND parent_kind='bucket-upload' AND object_id IS NOT NULL))))
);
CREATE TABLE tw_lineage_fixture.events(
 namespace_digest text NOT NULL REFERENCES tw_lineage_fixture.namespaces(namespace_digest),
 sequence bigint NOT NULL CHECK(sequence BETWEEN 1 AND 4096),epoch integer NOT NULL CHECK(epoch IN (1,2)),
 kind text NOT NULL CHECK(kind IN ('register-key','retire-key','admit','dispatch','uncertain','issued','never-dispatched','close','begin-barrier')),
 record_id uuid,request_digest text,barrier_id uuid UNIQUE,
 outcome_digest text,drain_digest text,unusable_digest text,inventory_digest text,exclusion_digest text,
 PRIMARY KEY(namespace_digest,sequence),UNIQUE(record_id,kind),
 FOREIGN KEY(record_id,namespace_digest) REFERENCES tw_lineage_fixture.nodes(record_id,namespace_digest),
 FOREIGN KEY(record_id,namespace_digest,request_digest) REFERENCES tw_lineage_fixture.nodes(record_id,namespace_digest,request_digest),
 CHECK(request_digest IS NULL OR request_digest~'^[a-f0-9]{64}$'),
 CHECK(outcome_digest IS NULL OR outcome_digest~'^[a-f0-9]{64}$'),
 CHECK(drain_digest IS NULL OR drain_digest~'^[a-f0-9]{64}$'),
 CHECK(unusable_digest IS NULL OR unusable_digest~'^[a-f0-9]{64}$'),
 CHECK(inventory_digest IS NULL OR inventory_digest~'^[a-f0-9]{64}$'),
 CHECK(exclusion_digest IS NULL OR exclusion_digest~'^[a-f0-9]{64}$'),
 CHECK((kind='begin-barrier' AND epoch=1 AND barrier_id IS NOT NULL AND record_id IS NULL AND request_digest IS NULL
 AND outcome_digest IS NULL AND drain_digest IS NULL AND unusable_digest IS NULL AND inventory_digest IS NULL AND exclusion_digest IS NULL)
 OR (kind<>'begin-barrier' AND barrier_id IS NULL AND record_id IS NOT NULL))
);
CREATE UNIQUE INDEX one_barrier ON tw_lineage_fixture.events(namespace_digest) WHERE kind='begin-barrier';
CREATE FUNCTION tw_lineage_fixture.deny_history() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $immutable$
BEGIN RAISE EXCEPTION 'Synthetic lineage immutable' USING errcode='42501';END $immutable$;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_lineage_fixture.namespaces FOR EACH ROW EXECUTE FUNCTION tw_lineage_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_lineage_fixture.namespaces FOR EACH STATEMENT EXECUTE FUNCTION tw_lineage_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_lineage_fixture.objects FOR EACH ROW EXECUTE FUNCTION tw_lineage_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_lineage_fixture.objects FOR EACH STATEMENT EXECUTE FUNCTION tw_lineage_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_lineage_fixture.nodes FOR EACH ROW EXECUTE FUNCTION tw_lineage_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_lineage_fixture.nodes FOR EACH STATEMENT EXECUTE FUNCTION tw_lineage_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_lineage_fixture.events FOR EACH ROW EXECUTE FUNCTION tw_lineage_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_lineage_fixture.events FOR EACH STATEMENT EXECUTE FUNCTION tw_lineage_fixture.deny_history();
-- Existing singleton lock also serializes absent namespace creation.
-- coverage_digest is synthetic, not proof of real provider equivalence.
CREATE FUNCTION tw_lineage_fixture.create_namespace(p_namespace text,p_coverage text) RETURNS text
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $create$
BEGIN
 IF p_namespace IS NULL OR p_namespace!~'^[a-f0-9]{64}$' OR p_coverage IS NULL OR p_coverage!~'^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'Invalid namespace fixture' USING errcode='22023';END IF;
 PERFORM 1 FROM tw_lineage_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing';END IF;
 IF EXISTS(SELECT 1 FROM tw_lineage_fixture.namespaces WHERE namespace_digest=p_namespace)
 THEN RAISE EXCEPTION 'Stale lifecycle fixture head' USING errcode='40001';END IF;
 INSERT INTO tw_lineage_fixture.namespaces VALUES(p_namespace,p_coverage);
 INSERT INTO tw_lineage_fixture.meter(namespace_digest) VALUES(p_namespace);
 RETURN p_namespace;
END $create$;
CREATE FUNCTION tw_lineage_fixture.latest(p_id uuid) RETURNS text
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $latest$
 SELECT kind FROM tw_lineage_fixture.events WHERE record_id=p_id ORDER BY sequence DESC LIMIT 1
$latest$;
-- Ancestry remains usable in this synthetic model only if every token
-- is issued and its original key is active. Rotation never deletes history.
CREATE FUNCTION tw_lineage_fixture.live_ancestry(p_id uuid,p_namespace text) RETURNS boolean
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $live$
 WITH RECURSIVE ancestors AS (
  SELECT record_id,parent_id,kind FROM tw_lineage_fixture.nodes WHERE record_id=p_id AND namespace_digest=p_namespace
  UNION ALL
  SELECT n.record_id,n.parent_id,n.kind FROM tw_lineage_fixture.nodes n JOIN ancestors a ON n.record_id=a.parent_id
   WHERE n.namespace_digest=p_namespace
 )
 SELECT count(*)>0 AND count(*) FILTER(WHERE kind='key')=1 AND
  coalesce(bool_and(CASE WHEN kind='key' THEN tw_lineage_fixture.latest(record_id)='register-key'
    ELSE tw_lineage_fixture.latest(record_id)='issued' END IS TRUE),false) FROM ancestors
$live$;
-- Only synthetic lifecycle transitions; evidence fields are references.
-- Exact event shape and transition rules live here, not SQL shape alone.
CREATE FUNCTION tw_lineage_fixture.append_event(p_namespace text,p_sequence bigint,p_epoch integer,p_kind text,p_id uuid,
 p_node_kind text DEFAULT NULL,p_parent uuid DEFAULT NULL,p_request text DEFAULT NULL,p_object uuid DEFAULT NULL,
 p_outcome text DEFAULT NULL,p_drain text DEFAULT NULL,p_unusable text DEFAULT NULL,p_inventory text DEFAULT NULL,p_exclusion text DEFAULT NULL)
 RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $append$
DECLARE head bigint;n bigint;epoch_now integer;v tw_lineage_fixture.nodes%rowtype;
 parent_node tw_lineage_fixture.nodes%rowtype;prior text;delta bigint:=1;
BEGIN
 IF p_namespace IS NULL OR p_namespace!~'^[a-f0-9]{64}$' OR p_sequence IS NULL OR p_sequence<0 OR p_epoch IS NULL OR p_epoch NOT IN (1,2)
 OR p_id IS NULL OR p_kind IS NULL OR p_kind NOT IN ('register-key','retire-key','admit','dispatch','uncertain','issued','never-dispatched','close','begin-barrier')
 OR EXISTS(SELECT 1 FROM unnest(ARRAY[p_request,p_outcome,p_drain,p_unusable,p_inventory,p_exclusion]) AS x(candidate_digest) WHERE x.candidate_digest IS NOT NULL AND x.candidate_digest!~'^[a-f0-9]{64}$')
 THEN RAISE EXCEPTION 'Invalid lifecycle fixture event' USING errcode='22023';END IF;
 PERFORM 1 FROM tw_lineage_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing';END IF;
 PERFORM 1 FROM tw_lineage_fixture.namespaces WHERE namespace_digest=p_namespace FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture namespace missing' USING errcode='42501';END IF;
 SELECT count(*),coalesce(max(sequence),0),CASE WHEN count(*) FILTER(WHERE kind='begin-barrier')=0 THEN 1 ELSE 2 END
 INTO n,head,epoch_now FROM tw_lineage_fixture.events WHERE namespace_digest=p_namespace;
 IF n<>head OR head>=4096 OR p_sequence<>head OR p_epoch<>epoch_now
 THEN RAISE EXCEPTION 'Stale lifecycle fixture head' USING errcode='40001';END IF;
 IF p_kind IN ('register-key','admit','dispatch','begin-barrier') AND epoch_now<>1
 THEN RAISE EXCEPTION 'Synthetic namespace barrier closed admission' USING errcode='42501';END IF;
 IF p_kind NOT IN ('admit','register-key') AND (p_node_kind IS NOT NULL OR p_parent IS NOT NULL OR p_object IS NOT NULL)
 THEN RAISE EXCEPTION 'Unexpected node input' USING errcode='22023';END IF;
 IF p_kind IN ('register-key','admit','dispatch','uncertain','begin-barrier') AND
  (p_outcome IS NOT NULL OR p_drain IS NOT NULL OR p_unusable IS NOT NULL OR p_inventory IS NOT NULL OR p_exclusion IS NOT NULL)
 THEN RAISE EXCEPTION 'Unexpected evidence reference' USING errcode='22023';END IF;
 IF p_kind='register-key' THEN
  IF p_node_kind IS DISTINCT FROM 'key' OR p_parent IS NOT NULL OR p_request IS NOT NULL OR p_object IS NOT NULL
  THEN RAISE EXCEPTION 'Invalid key record' USING errcode='22023';END IF;
  INSERT INTO tw_lineage_fixture.nodes VALUES(p_id,p_namespace,'key',NULL,NULL,NULL,NULL);delta:=2;
 ELSIF p_kind='begin-barrier' THEN
  IF p_request IS NOT NULL THEN RAISE EXCEPTION 'Invalid barrier input' USING errcode='22023';END IF;
 ELSIF p_kind='admit' THEN
  IF p_node_kind IS NULL OR p_node_kind NOT IN ('account','bucket-upload','writer') OR p_parent IS NULL OR p_request IS NULL
  THEN RAISE EXCEPTION 'Invalid descendant record' USING errcode='22023';END IF;
  SELECT * INTO parent_node FROM tw_lineage_fixture.nodes WHERE record_id=p_parent AND namespace_digest=p_namespace;
  IF NOT FOUND OR NOT tw_lineage_fixture.live_ancestry(p_parent,p_namespace)
  THEN RAISE EXCEPTION 'Synthetic ancestry unavailable' USING errcode='42501';END IF;
  INSERT INTO tw_lineage_fixture.nodes VALUES(p_id,p_namespace,p_node_kind,p_parent,parent_node.kind,p_request,p_object);delta:=2;
 ELSE
  SELECT * INTO v FROM tw_lineage_fixture.nodes WHERE record_id=p_id AND namespace_digest=p_namespace;
  IF NOT FOUND OR v.request_digest IS DISTINCT FROM p_request THEN RAISE EXCEPTION 'Synthetic record mismatch' USING errcode='42501';END IF;
  prior:=tw_lineage_fixture.latest(p_id);
  IF p_kind='retire-key' THEN
   IF v.kind<>'key' OR prior IS DISTINCT FROM 'register-key' OR p_outcome IS NULL OR p_drain IS NOT NULL OR p_unusable IS NOT NULL OR p_inventory IS NOT NULL OR p_exclusion IS NOT NULL
   THEN RAISE EXCEPTION 'Synthetic retirement denied' USING errcode='42501';END IF;
  ELSIF p_kind='dispatch' THEN
   IF v.kind='key' OR prior IS DISTINCT FROM 'admit' OR NOT tw_lineage_fixture.live_ancestry(v.parent_id,p_namespace)
   THEN RAISE EXCEPTION 'Synthetic dispatch denied' USING errcode='42501';END IF;
  ELSIF p_kind='uncertain' THEN
   IF prior IS DISTINCT FROM 'dispatch' THEN RAISE EXCEPTION 'Synthetic uncertainty denied' USING errcode='42501';END IF;
  ELSIF p_kind='issued' THEN
   IF v.kind NOT IN ('account','bucket-upload') OR prior IS NULL OR prior NOT IN ('dispatch','uncertain')
   OR p_outcome IS NULL OR p_drain IS NOT NULL OR p_unusable IS NOT NULL OR p_inventory IS NOT NULL OR p_exclusion IS NOT NULL
   THEN RAISE EXCEPTION 'Synthetic issuance observation denied' USING errcode='42501';END IF;
  ELSIF p_kind='never-dispatched' THEN
   IF prior IS DISTINCT FROM 'admit' OR p_outcome IS NULL OR p_exclusion IS NULL OR p_drain IS NOT NULL OR p_unusable IS NOT NULL OR p_inventory IS NOT NULL
   THEN RAISE EXCEPTION 'Synthetic dispatch exclusion denied' USING errcode='42501';END IF;
  ELSIF p_kind='close' THEN
   IF v.kind='key' OR prior IS NULL OR prior NOT IN ('dispatch','uncertain','issued') OR p_outcome IS NULL OR p_drain IS NULL OR p_exclusion IS NOT NULL
   OR (v.kind='writer' AND (p_unusable IS NOT NULL OR p_inventory IS NOT NULL))
   OR (v.kind<>'writer' AND (p_unusable IS NULL OR p_inventory IS NULL))
   OR EXISTS(SELECT 1 FROM tw_lineage_fixture.nodes child WHERE child.parent_id=p_id AND coalesce(tw_lineage_fixture.latest(child.record_id),'') NOT IN ('close','never-dispatched'))
   THEN RAISE EXCEPTION 'Synthetic descendant closure denied' USING errcode='42501';END IF;
  END IF;
 END IF;
 INSERT INTO tw_lineage_fixture.events VALUES(p_namespace,head+1,epoch_now,p_kind,
 CASE WHEN p_kind<>'begin-barrier' THEN p_id END,p_request,CASE WHEN p_kind='begin-barrier' THEN p_id END,
 p_outcome,p_drain,p_unusable,p_inventory,p_exclusion);
 UPDATE tw_lineage_fixture.meter SET units=units+delta WHERE namespace_digest=p_namespace;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic meter missing';END IF;
 RETURN head+1;
END $append$;
-- Both events share a SQL transaction. Second insert failure must roll back
-- retirement and meter too. No credential is actually revoked or created.
CREATE FUNCTION tw_lineage_fixture.rotate_key(p_namespace text,p_sequence bigint,p_epoch integer,p_old uuid,p_new uuid,p_ref text)
 RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $rotate$
BEGIN
 IF p_epoch IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Synthetic rotation denied' USING errcode='42501';END IF;
 PERFORM tw_lineage_fixture.append_event(p_namespace,p_sequence,p_epoch,'retire-key',p_old,p_outcome=>p_ref);
 RETURN tw_lineage_fixture.append_event(p_namespace,p_sequence+1,p_epoch,'register-key',p_new,p_node_kind=>'key');
END $rotate$;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_lineage_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_lineage_fixture FROM PUBLIC;
COMMIT;
