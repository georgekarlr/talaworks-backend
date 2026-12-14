-- Synthetic PostgreSQL 16 fixture ONLY. Never use application/tenant data.
-- No tw_identity objects, real quota function, provider, spend or signer.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_fencing_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_identity') IS NOT NULL
 OR to_regnamespace('tw_fencing_fixture') IS NOT NULL
 THEN RAISE EXCEPTION 'Fresh synthetic fencing database required';END IF;
END $guard$;
CREATE SCHEMA tw_fencing_fixture;
REVOKE ALL ON SCHEMA tw_fencing_fixture FROM PUBLIC;
CREATE TABLE tw_fencing_fixture.budget(singleton boolean PRIMARY KEY CHECK(singleton));
INSERT INTO tw_fencing_fixture.budget VALUES(true);
CREATE TABLE tw_fencing_fixture.meter(org_id uuid PRIMARY KEY,units bigint NOT NULL DEFAULT 0 CHECK(units>=0));
CREATE TABLE tw_fencing_fixture.registry(
 object_id uuid PRIMARY KEY,org_id uuid NOT NULL REFERENCES tw_fencing_fixture.meter(org_id),
 physical_digest text NOT NULL CHECK(physical_digest~'^[a-f0-9]{64}$'),
 UNIQUE(object_id,org_id,physical_digest)
);
CREATE TABLE tw_fencing_fixture.scopes(
 object_id uuid PRIMARY KEY,org_id uuid NOT NULL,physical_digest text NOT NULL UNIQUE,
 UNIQUE(object_id,org_id),
 FOREIGN KEY(object_id,org_id,physical_digest) REFERENCES tw_fencing_fixture.registry(object_id,org_id,physical_digest)
);
CREATE TABLE tw_fencing_fixture.operations(
 operation_id uuid PRIMARY KEY,object_id uuid NOT NULL,org_id uuid NOT NULL,
 request_digest text NOT NULL CHECK(request_digest~'^[a-f0-9]{64}$'),
 UNIQUE(operation_id,object_id,org_id,request_digest),
 FOREIGN KEY(object_id,org_id) REFERENCES tw_fencing_fixture.scopes(object_id,org_id)
);
CREATE TABLE tw_fencing_fixture.fences(
 fence_id uuid PRIMARY KEY,object_id uuid NOT NULL UNIQUE,org_id uuid NOT NULL,
 UNIQUE(fence_id,object_id,org_id),
 FOREIGN KEY(object_id,org_id) REFERENCES tw_fencing_fixture.scopes(object_id,org_id)
);
CREATE TABLE tw_fencing_fixture.events(
 object_id uuid NOT NULL,org_id uuid NOT NULL,sequence bigint NOT NULL CHECK(sequence>0),
 epoch integer NOT NULL CHECK(epoch IN (1,2)),
 kind text NOT NULL CHECK(kind IN ('admit','dispatch','uncertain','begin-fence')),
 operation_id uuid,request_digest text,fence_id uuid,
 PRIMARY KEY(object_id,sequence),UNIQUE(operation_id,kind),UNIQUE(fence_id,kind),
 CHECK((kind='begin-fence' AND epoch=1 AND fence_id IS NOT NULL AND operation_id IS NULL AND request_digest IS NULL)
 OR (kind IN ('admit','dispatch','uncertain') AND fence_id IS NULL AND operation_id IS NOT NULL
 AND request_digest IS NOT NULL AND (kind='uncertain' OR epoch=1))),
 FOREIGN KEY(object_id,org_id) REFERENCES tw_fencing_fixture.scopes(object_id,org_id),
 FOREIGN KEY(operation_id,object_id,org_id,request_digest) REFERENCES tw_fencing_fixture.operations(operation_id,object_id,org_id,request_digest),
 FOREIGN KEY(fence_id,object_id,org_id) REFERENCES tw_fencing_fixture.fences(fence_id,object_id,org_id)
);
-- Synthetic one-unit row accounting; explicitly NOT application byte metering.
CREATE FUNCTION tw_fencing_fixture.meter_insert() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $meter$
BEGIN
 UPDATE tw_fencing_fixture.meter SET units=units+1 WHERE org_id=NEW.org_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Missing synthetic meter';END IF;
 RETURN NULL;
END $meter$;
CREATE TRIGGER meter_insert AFTER INSERT ON tw_fencing_fixture.scopes FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.meter_insert();
CREATE TRIGGER meter_insert AFTER INSERT ON tw_fencing_fixture.operations FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.meter_insert();
CREATE TRIGGER meter_insert AFTER INSERT ON tw_fencing_fixture.fences FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.meter_insert();
CREATE TRIGGER meter_insert AFTER INSERT ON tw_fencing_fixture.events FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.meter_insert();
CREATE FUNCTION tw_fencing_fixture.deny_history() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $immutable$
BEGIN RAISE EXCEPTION 'Fixture history immutable' USING errcode='42501';END $immutable$;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_fencing_fixture.registry FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_fencing_fixture.registry FOR EACH STATEMENT EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_fencing_fixture.scopes FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_fencing_fixture.scopes FOR EACH STATEMENT EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_fencing_fixture.operations FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_fencing_fixture.operations FOR EACH STATEMENT EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_fencing_fixture.fences FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_fencing_fixture.fences FOR EACH STATEMENT EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_fencing_fixture.events FOR EACH ROW EXECUTE FUNCTION tw_fencing_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_fencing_fixture.events FOR EACH STATEMENT EXECUTE FUNCTION tw_fencing_fixture.deny_history();
-- No confirmation, closure evidence, spend, terminal, or reopening here.
-- The caller compares a synthetic sequence and epoch, not the production
-- journal digest. A future real adapter must additionally validate full
-- history, identity, actor/session, role and independent evidence.
CREATE FUNCTION tw_fencing_fixture.append_event(p_object uuid,p_org uuid,p_physical text,
 p_sequence bigint,p_epoch integer,p_kind text,p_id uuid,p_digest text)
 RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $append$
DECLARE r tw_fencing_fixture.registry%rowtype;
 head bigint;n bigint;fences bigint;epoch_now integer;prior text;
BEGIN
 IF p_object IS NULL OR p_org IS NULL OR p_physical IS NULL OR p_physical!~'^[a-f0-9]{64}$'
 OR p_sequence IS NULL OR p_sequence<0 OR p_epoch IS NULL OR p_epoch NOT IN (1,2)
 OR p_kind IS NULL OR p_kind NOT IN ('admit','dispatch','uncertain','begin-fence') OR p_id IS NULL
 OR (p_kind='begin-fence' AND p_digest IS NOT NULL)
 OR (p_kind<>'begin-fence' AND (p_digest IS NULL OR p_digest!~'^[a-f0-9]{64}$'))
 THEN RAISE EXCEPTION 'Invalid fixture append' USING errcode='22023';END IF;
 -- A shared synthetic budget lock models the proposed conservative order.
 -- Lock the existing registry row even when no journal scope exists yet.
 PERFORM 1 FROM tw_fencing_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing';END IF;
 SELECT * INTO r FROM tw_fencing_fixture.registry WHERE object_id=p_object FOR UPDATE;
 IF NOT FOUND OR r.org_id IS DISTINCT FROM p_org OR r.physical_digest IS DISTINCT FROM p_physical
 THEN RAISE EXCEPTION 'Fixture identity mismatch' USING errcode='42501';END IF;
 SELECT count(*),coalesce(max(sequence),0),count(*) FILTER(WHERE kind='begin-fence')
 INTO n,head,fences FROM tw_fencing_fixture.events WHERE object_id=p_object;
 IF n<>head OR fences>1 OR head>=4096 THEN RAISE EXCEPTION 'Fixture journal invalid' USING errcode='40001';END IF;
 epoch_now:=CASE WHEN fences=0 THEN 1 ELSE 2 END;
 IF p_sequence<>head OR p_epoch<>epoch_now THEN RAISE EXCEPTION 'Stale fixture head' USING errcode='40001';END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_fencing_fixture.scopes WHERE object_id=p_object) THEN
  IF head<>0 OR p_kind NOT IN ('admit','begin-fence') THEN RAISE EXCEPTION 'Fixture scope missing' USING errcode='42501';END IF;
  INSERT INTO tw_fencing_fixture.scopes VALUES(p_object,p_org,p_physical);
 END IF;
 IF p_kind IN ('admit','dispatch','begin-fence') AND epoch_now<>1
 THEN RAISE EXCEPTION 'Fixture writer fence closing' USING errcode='42501';END IF;
 IF p_kind='admit' THEN
  INSERT INTO tw_fencing_fixture.operations VALUES(p_id,p_object,p_org,p_digest);
 ELSIF p_kind='begin-fence' THEN
  INSERT INTO tw_fencing_fixture.fences VALUES(p_id,p_object,p_org);
 ELSE
  PERFORM 1 FROM tw_fencing_fixture.operations WHERE operation_id=p_id AND object_id=p_object AND org_id=p_org AND request_digest=p_digest;
  IF NOT FOUND THEN RAISE EXCEPTION 'Fixture operation mismatch' USING errcode='42501';END IF;
  SELECT kind INTO prior FROM tw_fencing_fixture.events WHERE object_id=p_object AND operation_id=p_id ORDER BY sequence DESC LIMIT 1;
  IF prior IS DISTINCT FROM (CASE WHEN p_kind='dispatch' THEN 'admit' ELSE 'dispatch' END)
  THEN RAISE EXCEPTION 'Fixture transition denied' USING errcode='42501';END IF;
 END IF;
 INSERT INTO tw_fencing_fixture.events(object_id,org_id,sequence,epoch,kind,operation_id,request_digest,fence_id)
 VALUES(p_object,p_org,head+1,epoch_now,p_kind,CASE WHEN p_kind<>'begin-fence' THEN p_id END,p_digest,CASE WHEN p_kind='begin-fence' THEN p_id END);
 RETURN head+1;
END $append$;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_fencing_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_fencing_fixture FROM PUBLIC;
INSERT INTO tw_fencing_fixture.meter(org_id) VALUES('10000000-0000-4000-8000-000000000001'),('10000000-0000-4000-8000-000000000002');
INSERT INTO tw_fencing_fixture.registry VALUES
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',repeat('a',64)),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001',repeat('b',64)),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002',repeat('c',64)),
 ('20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000002',repeat('a',64)),
 ('20000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000002',repeat('d',64));
COMMIT;
