-- Synthetic extension of the Phase 11 fixture, never application SQL.
-- No authentic receipts, provider effects, operational permission or RPC.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_dual_fencing_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_identity') IS NOT NULL
 OR to_regclass('tw_dual_fixture.commits') IS NULL
 OR to_regclass('tw_dual_fixture.attempts') IS NOT NULL
 THEN RAISE EXCEPTION 'Fresh synthetic admission fixture required';END IF;
 IF EXISTS(SELECT 1 FROM tw_dual_fixture.commits)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.operations)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.namespace_events)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.object_events)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.meter WHERE units<>0)
 THEN RAISE EXCEPTION 'Admission extension requires unused Phase 11 fixture';END IF;
END $guard$;
CREATE TABLE tw_dual_fixture.attempts(
 attempt_id uuid PRIMARY KEY,proposal_digest text NOT NULL CHECK(proposal_digest~'^[a-f0-9]{64}$'),
 namespace_digest text NOT NULL,membership_revision bigint NOT NULL CHECK(membership_revision>0),
 object_id uuid NOT NULL,org_id uuid NOT NULL,physical_digest text NOT NULL CHECK(physical_digest~'^[a-f0-9]{64}$'),
 identity_digest text NOT NULL CHECK(identity_digest~'^[a-f0-9]{64}$'),
 actor_id uuid NOT NULL,session_id uuid NOT NULL,operation_id uuid NOT NULL,
 request_digest text NOT NULL CHECK(request_digest~'^[a-f0-9]{64}$'),
 expected_joined_digest text NOT NULL CHECK(expected_joined_digest~'^[a-f0-9]{64}$'),
 next_joined_digest text NOT NULL CHECK(next_joined_digest~'^[a-f0-9]{64}$' AND next_joined_digest<>expected_joined_digest),
 namespace_sequence bigint NOT NULL CHECK(namespace_sequence BETWEEN 1 AND 4096),
 namespace_epoch integer NOT NULL CHECK(namespace_epoch IN (1,2)),
 object_sequence bigint NOT NULL CHECK(object_sequence BETWEEN 1 AND 4096),
 object_epoch integer NOT NULL CHECK(object_epoch=1),
 kind text NOT NULL CHECK(kind IN ('admit','dispatch','uncertain') AND (kind='uncertain' OR namespace_epoch=1)),
 UNIQUE(attempt_id,namespace_digest,membership_revision,namespace_sequence,namespace_epoch,object_id,org_id,object_sequence,object_epoch,kind,operation_id,request_digest),
 FOREIGN KEY(namespace_digest,membership_revision) REFERENCES tw_dual_fixture.namespaces(namespace_digest,membership_revision),
 FOREIGN KEY(object_id,org_id,namespace_digest) REFERENCES tw_dual_fixture.objects(object_id,org_id,namespace_digest)
);
-- In this fixture only, the paired commit ID equals the attempt ID.
-- A rejected row has NULL committed_id and cannot satisfy a commit's FK.
CREATE TABLE tw_dual_fixture.terminals(
 attempt_id uuid PRIMARY KEY REFERENCES tw_dual_fixture.attempts(attempt_id),
 outcome text NOT NULL CHECK(outcome IN ('committed','rejected-final')),
 evidence_digest text NOT NULL CHECK(evidence_digest~'^[a-f0-9]{64}$'),
 committed_id uuid GENERATED ALWAYS AS (CASE WHEN outcome='committed' THEN attempt_id END) STORED UNIQUE
);
ALTER TABLE tw_dual_fixture.commits ADD COLUMN required_attempt_id uuid
 GENERATED ALWAYS AS (CASE WHEN kind<>'begin-barrier' THEN commit_id END) STORED;
-- A namespace-only barrier must never satisfy a committed attempt terminal.
ALTER TABLE tw_dual_fixture.commits ADD CONSTRAINT unique_paired_attempt UNIQUE(required_attempt_id);
ALTER TABLE tw_dual_fixture.terminals ADD CONSTRAINT paired_commit_required
 FOREIGN KEY(committed_id) REFERENCES tw_dual_fixture.commits(required_attempt_id) DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE tw_dual_fixture.commits ADD CONSTRAINT exact_attempt_required
 FOREIGN KEY(required_attempt_id,namespace_digest,membership_revision,namespace_sequence,namespace_epoch,object_id,org_id,object_sequence,object_epoch,kind,operation_id,request_digest)
 REFERENCES tw_dual_fixture.attempts(attempt_id,namespace_digest,membership_revision,namespace_sequence,namespace_epoch,object_id,org_id,object_sequence,object_epoch,kind,operation_id,request_digest)
 DEFERRABLE INITIALLY DEFERRED;
ALTER TABLE tw_dual_fixture.commits ADD CONSTRAINT committed_terminal_required
 FOREIGN KEY(required_attempt_id) REFERENCES tw_dual_fixture.terminals(committed_id) DEFERRABLE INITIALLY DEFERRED;
-- The reverse paired-only FK prevents a barrier from satisfying a
-- committed terminal, but a barrier must not consume an unresolved attempt
-- UUID either. Serialize both insertion directions on the existing budget.
-- Fixture owner can still bypass triggers; this is not a global allocator.
CREATE FUNCTION tw_dual_fixture.exclude_barrier_attempt_alias() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $alias$
BEGIN
 IF TG_TABLE_NAME='attempts' THEN
  PERFORM 1 FROM tw_dual_fixture.budget WHERE singleton FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing'; END IF;
  IF EXISTS(SELECT 1 FROM tw_dual_fixture.commits
    WHERE commit_id=NEW.attempt_id AND kind='begin-barrier') THEN
   RAISE EXCEPTION 'Synthetic barrier and attempt identity collision' USING errcode='23505';
  END IF;
 ELSIF NEW.kind='begin-barrier' THEN
  PERFORM 1 FROM tw_dual_fixture.budget WHERE singleton FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing'; END IF;
  IF EXISTS(SELECT 1 FROM tw_dual_fixture.attempts WHERE attempt_id=NEW.commit_id) THEN
   RAISE EXCEPTION 'Synthetic barrier and attempt identity collision' USING errcode='23505';
  END IF;
 END IF;
 RETURN NEW;
END $alias$;
CREATE TRIGGER exclude_barrier_alias BEFORE INSERT ON tw_dual_fixture.attempts
 FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.exclude_barrier_attempt_alias();
CREATE TRIGGER exclude_attempt_alias BEFORE INSERT ON tw_dual_fixture.commits
 FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.exclude_barrier_attempt_alias();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.attempts FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.attempts FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.terminals FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.terminals FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
-- Submission persists independently of a later commit or rejection.
-- Actual proposal hash, membership, actor and session provenance are not
-- authenticated here; this fixture checks only fixed synthetic identities.
CREATE FUNCTION tw_dual_fixture.submit_attempt(
 p_attempt uuid,p_proposal text,p_namespace text,p_revision bigint,p_object uuid,p_org uuid,p_physical text,
 p_identity text,p_actor uuid,p_session uuid,p_operation uuid,p_request text,p_expected text,p_next text,
 p_nseq bigint,p_nepoch integer,p_oseq bigint,p_kind text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $submit$
DECLARE n tw_dual_fixture.namespaces%rowtype;o tw_dual_fixture.objects%rowtype;
BEGIN
 PERFORM 1 FROM tw_dual_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing';END IF;
 SELECT * INTO n FROM tw_dual_fixture.namespaces WHERE namespace_digest=p_namespace FOR UPDATE;
 IF NOT FOUND OR n.membership_revision IS DISTINCT FROM p_revision
 THEN RAISE EXCEPTION 'Synthetic attempt membership mismatch' USING errcode='42501';END IF;
 SELECT * INTO o FROM tw_dual_fixture.objects WHERE object_id=p_object FOR UPDATE;
 IF NOT FOUND OR o.namespace_digest IS DISTINCT FROM p_namespace OR o.org_id IS DISTINCT FROM p_org OR o.physical_digest IS DISTINCT FROM p_physical
 THEN RAISE EXCEPTION 'Synthetic attempt identity mismatch' USING errcode='42501';END IF;
 INSERT INTO tw_dual_fixture.attempts VALUES(p_attempt,p_proposal,p_namespace,p_revision,p_object,p_org,p_physical,
  p_identity,p_actor,p_session,p_operation,p_request,p_expected,p_next,p_nseq,p_nepoch,p_oseq,1,p_kind);
 UPDATE tw_dual_fixture.meter SET units=units+1 WHERE namespace_digest=p_namespace;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic meter missing';END IF;
 RETURN p_attempt;
END $submit$;
-- Commit and rejection are competing terminal transitions under one lock.
-- This is a fixture protocol, not a production terminal rejection issuer.
CREATE FUNCTION tw_dual_fixture.resolve_attempt(p_attempt uuid,p_proposal text,p_outcome text,p_evidence text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $resolve$
DECLARE a tw_dual_fixture.attempts%rowtype;
BEGIN
 IF p_attempt IS NULL OR p_proposal IS NULL OR p_proposal!~'^[a-f0-9]{64}$'
 OR p_outcome IS NULL OR p_outcome NOT IN ('committed','rejected-final')
 OR p_evidence IS NULL OR p_evidence!~'^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'Invalid synthetic resolution' USING errcode='22023';END IF;
 PERFORM 1 FROM tw_dual_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing';END IF;
 SELECT * INTO a FROM tw_dual_fixture.attempts WHERE attempt_id=p_attempt FOR UPDATE;
 IF NOT FOUND OR a.proposal_digest IS DISTINCT FROM p_proposal
 THEN RAISE EXCEPTION 'Synthetic attempt mismatch' USING errcode='42501';END IF;
 IF EXISTS(SELECT 1 FROM tw_dual_fixture.terminals WHERE attempt_id=p_attempt)
 THEN RAISE EXCEPTION 'Synthetic attempt already terminal' USING errcode='40001';END IF;
 IF p_outcome='committed' THEN
  PERFORM tw_dual_fixture.append_pair(a.namespace_digest,a.membership_revision,a.namespace_sequence-1,a.namespace_epoch,
   a.object_id,a.org_id,a.physical_digest,a.object_sequence-1,a.kind,a.operation_id,a.request_digest,a.attempt_id,NULL);
 END IF;
 INSERT INTO tw_dual_fixture.terminals(attempt_id,outcome,evidence_digest) VALUES(p_attempt,p_outcome,p_evidence);
 UPDATE tw_dual_fixture.meter SET units=units+1 WHERE namespace_digest=a.namespace_digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic meter missing';END IF;
 RETURN p_attempt;
END $resolve$;
-- Exact read, no side effect. Missing attempt, mismatched digest, or missing
-- terminal remains unknown. Even matching references are not authority.
CREATE FUNCTION tw_dual_fixture.lookup_attempt(p_attempt uuid,p_proposal text) RETURNS text
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $lookup$
 SELECT coalesce((SELECT t.outcome FROM tw_dual_fixture.attempts a JOIN tw_dual_fixture.terminals t USING(attempt_id)
 WHERE a.attempt_id=p_attempt AND a.proposal_digest=p_proposal),'unknown')
$lookup$;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_dual_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_dual_fixture FROM PUBLIC;
COMMIT;
