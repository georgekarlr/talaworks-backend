-- Phase 16 synthetic dispatch ownership extension, NEVER application SQL.
-- No credential, provider request, operational permit, or receipt issuer.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'tw_dual_fencing_fixture' OR inet_server_addr() IS NOT NULL
 OR current_user<>'fixture' OR session_user<>'fixture'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 OR to_regnamespace('tw_identity') IS NOT NULL
 OR to_regclass('tw_dual_fixture.attempts') IS NULL
 OR to_regclass('tw_dual_fixture.terminals') IS NULL
 OR to_regclass('tw_dual_fixture.handoffs') IS NOT NULL
 THEN RAISE EXCEPTION 'Fresh synthetic handoff fixture required';END IF;
 IF EXISTS(SELECT 1 FROM tw_dual_fixture.attempts)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.terminals)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.commits)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.operations)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.namespace_events)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.object_events)
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.meter WHERE units<>0)
 THEN RAISE EXCEPTION 'Handoff extension requires unused base fixtures';END IF;
END $guard$;
ALTER TABLE tw_dual_fixture.commits ADD UNIQUE(commit_id,operation_id,namespace_digest,kind);
ALTER TABLE tw_dual_fixture.attempts ADD UNIQUE(attempt_id,proposal_digest);
ALTER TABLE tw_dual_fixture.terminals ADD UNIQUE(committed_id,evidence_digest);
CREATE TABLE tw_dual_fixture.handoffs(
 handoff_id uuid PRIMARY KEY,
 attempt_id uuid NOT NULL UNIQUE,operation_id uuid NOT NULL UNIQUE,
 namespace_digest text NOT NULL,kind text NOT NULL CHECK(kind='dispatch'),
 proposal_digest text NOT NULL CHECK(proposal_digest~'^[a-f0-9]{64}$'),
 commit_evidence_digest text NOT NULL CHECK(commit_evidence_digest~'^[a-f0-9]{64}$'),
 owner_instance_id uuid NOT NULL,transport_digest text NOT NULL CHECK(transport_digest~'^[a-f0-9]{64}$'),
 claim_digest text NOT NULL CHECK(claim_digest~'^[a-f0-9]{64}$'),
 UNIQUE(handoff_id,owner_instance_id,transport_digest),
 FOREIGN KEY(attempt_id,operation_id,namespace_digest,kind)
  REFERENCES tw_dual_fixture.commits(commit_id,operation_id,namespace_digest,kind),
 FOREIGN KEY(attempt_id,proposal_digest) REFERENCES tw_dual_fixture.attempts(attempt_id,proposal_digest),
 FOREIGN KEY(attempt_id,commit_evidence_digest) REFERENCES tw_dual_fixture.terminals(committed_id,evidence_digest)
);
-- Exactly one decision: mark possible-send OR permanently exclude before send.
-- Claim alone is outstanding. Missing marker NEVER proves no send.
CREATE TABLE tw_dual_fixture.handoff_boundaries(
 handoff_id uuid PRIMARY KEY,owner_instance_id uuid NOT NULL,transport_digest text NOT NULL,
 kind text NOT NULL CHECK(kind IN ('possible-send','excluded-before-send')),
 marker_digest text,revocation_digest text,exclusion_digest text,
 UNIQUE(handoff_id,kind),
 FOREIGN KEY(handoff_id,owner_instance_id,transport_digest)
  REFERENCES tw_dual_fixture.handoffs(handoff_id,owner_instance_id,transport_digest),
 CHECK(marker_digest IS NULL OR marker_digest~'^[a-f0-9]{64}$'),
 CHECK(revocation_digest IS NULL OR revocation_digest~'^[a-f0-9]{64}$'),
 CHECK(exclusion_digest IS NULL OR exclusion_digest~'^[a-f0-9]{64}$'),
 CHECK((kind='possible-send' AND marker_digest IS NOT NULL AND revocation_digest IS NULL AND exclusion_digest IS NULL)
 OR (kind='excluded-before-send' AND marker_digest IS NULL AND revocation_digest IS NOT NULL AND exclusion_digest IS NOT NULL))
);
CREATE TABLE tw_dual_fixture.handoff_observations(
 handoff_id uuid NOT NULL,sequence bigint NOT NULL CHECK(sequence BETWEEN 1 AND 128),
 owner_instance_id uuid NOT NULL,transport_digest text NOT NULL,
 boundary_kind text NOT NULL CHECK(boundary_kind='possible-send'),
 source text NOT NULL CHECK(source IN ('response','reconciliation')),
 outcome_record_id uuid,outcome_digest text CHECK(outcome_digest~'^[a-f0-9]{64}$'),
 PRIMARY KEY(handoff_id,sequence),
 FOREIGN KEY(handoff_id,owner_instance_id,transport_digest)
  REFERENCES tw_dual_fixture.handoffs(handoff_id,owner_instance_id,transport_digest),
 FOREIGN KEY(handoff_id,boundary_kind) REFERENCES tw_dual_fixture.handoff_boundaries(handoff_id,kind),
 CHECK((outcome_record_id IS NULL AND outcome_digest IS NULL) OR (outcome_record_id IS NOT NULL AND outcome_digest IS NOT NULL))
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.handoffs FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.handoffs FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.handoff_boundaries FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.handoff_boundaries FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON tw_dual_fixture.handoff_observations FOR EACH ROW EXECUTE FUNCTION tw_dual_fixture.deny_history();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON tw_dual_fixture.handoff_observations FOR EACH STATEMENT EXECUTE FUNCTION tw_dual_fixture.deny_history();
-- The fixture cannot authenticate a live worker incarnation or initial
-- response. The synthetic caller supplies those references. No returned
-- UUID is a grant, and no real claim path is mounted.
CREATE FUNCTION tw_dual_fixture.claim_handoff(p_handoff uuid,p_attempt uuid,p_proposal text,p_commit_evidence text,
 p_owner uuid,p_transport text,p_claim text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $claim$
DECLARE a tw_dual_fixture.attempts%rowtype;
BEGIN
 PERFORM 1 FROM tw_dual_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing';END IF;
 SELECT * INTO a FROM tw_dual_fixture.attempts WHERE attempt_id=p_attempt;
 IF NOT FOUND OR a.kind<>'dispatch' OR a.proposal_digest IS DISTINCT FROM p_proposal
 OR NOT EXISTS(SELECT 1 FROM tw_dual_fixture.terminals WHERE committed_id=p_attempt AND evidence_digest=p_commit_evidence)
 THEN RAISE EXCEPTION 'Synthetic dispatch reference mismatch' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_dual_fixture.namespaces WHERE namespace_digest=a.namespace_digest FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic namespace missing';END IF;
 IF EXISTS(SELECT 1 FROM tw_dual_fixture.handoffs WHERE attempt_id=p_attempt OR operation_id=a.operation_id OR handoff_id=p_handoff)
 THEN RAISE EXCEPTION 'Synthetic handoff already claimed' USING errcode='40001';END IF;
 IF EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE namespace_digest=a.namespace_digest AND kind='begin-barrier')
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE operation_id=a.operation_id AND kind='uncertain')
 THEN RAISE EXCEPTION 'Synthetic handoff closed' USING errcode='42501';END IF;
 INSERT INTO tw_dual_fixture.handoffs VALUES(p_handoff,p_attempt,a.operation_id,a.namespace_digest,'dispatch',
  p_proposal,p_commit_evidence,p_owner,p_transport,p_claim);
 UPDATE tw_dual_fixture.meter SET units=units+1 WHERE namespace_digest=a.namespace_digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic meter missing';END IF;
 RETURN p_handoff;
END $claim$;
-- Marker is a possible-send boundary, never a provider acknowledgement.
-- Both competing transitions serialize with barrier through the shared lock.
CREATE FUNCTION tw_dual_fixture.record_handoff_boundary(p_handoff uuid,p_owner uuid,p_transport text,p_kind text,
 p_marker text,p_revocation text,p_exclusion text)
 RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $boundary$
DECLARE h tw_dual_fixture.handoffs%rowtype;
BEGIN
 PERFORM 1 FROM tw_dual_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing';END IF;
 SELECT * INTO h FROM tw_dual_fixture.handoffs WHERE handoff_id=p_handoff;
 IF NOT FOUND OR h.owner_instance_id IS DISTINCT FROM p_owner OR h.transport_digest IS DISTINCT FROM p_transport
 THEN RAISE EXCEPTION 'Synthetic owner mismatch' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_dual_fixture.namespaces WHERE namespace_digest=h.namespace_digest FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic namespace missing';END IF;
 PERFORM 1 FROM tw_dual_fixture.handoffs WHERE handoff_id=p_handoff FOR UPDATE;
 IF EXISTS(SELECT 1 FROM tw_dual_fixture.handoff_boundaries WHERE handoff_id=p_handoff)
 THEN RAISE EXCEPTION 'Synthetic boundary already recorded' USING errcode='40001';END IF;
 IF p_kind='possible-send' AND (EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE namespace_digest=h.namespace_digest AND kind='begin-barrier')
 OR EXISTS(SELECT 1 FROM tw_dual_fixture.commits WHERE operation_id=h.operation_id AND kind='uncertain'))
 THEN RAISE EXCEPTION 'Synthetic handoff closed' USING errcode='42501';END IF;
 INSERT INTO tw_dual_fixture.handoff_boundaries VALUES(p_handoff,p_owner,p_transport,p_kind,p_marker,p_revocation,p_exclusion);
 UPDATE tw_dual_fixture.meter SET units=units+1 WHERE namespace_digest=h.namespace_digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic meter missing';END IF;
 RETURN p_handoff;
END $boundary$;
-- Observations are not trusted provider outcomes. A missing reference is
-- represented by two NULLs. Once recorded, conflicting references persist.
CREATE FUNCTION tw_dual_fixture.observe_handoff(p_handoff uuid,p_owner uuid,p_transport text,p_sequence bigint,
 p_source text,p_record uuid,p_outcome text)
 RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $observe$
DECLARE h tw_dual_fixture.handoffs%rowtype;head bigint;n bigint;
BEGIN
 PERFORM 1 FROM tw_dual_fixture.budget WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Fixture budget missing';END IF;
 SELECT * INTO h FROM tw_dual_fixture.handoffs WHERE handoff_id=p_handoff;
 IF NOT FOUND OR h.owner_instance_id IS DISTINCT FROM p_owner OR h.transport_digest IS DISTINCT FROM p_transport
 THEN RAISE EXCEPTION 'Synthetic owner mismatch' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_dual_fixture.namespaces WHERE namespace_digest=h.namespace_digest FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic namespace missing';END IF;
 PERFORM 1 FROM tw_dual_fixture.handoffs WHERE handoff_id=p_handoff FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM tw_dual_fixture.handoff_boundaries WHERE handoff_id=p_handoff AND kind='possible-send')
 THEN RAISE EXCEPTION 'Synthetic send boundary missing' USING errcode='42501';END IF;
 SELECT count(*),coalesce(max(sequence),0) INTO n,head FROM tw_dual_fixture.handoff_observations WHERE handoff_id=p_handoff;
 IF n<>head OR head>=128 OR p_sequence IS DISTINCT FROM head+1
 THEN RAISE EXCEPTION 'Stale synthetic observation head' USING errcode='40001';END IF;
 INSERT INTO tw_dual_fixture.handoff_observations VALUES(p_handoff,p_sequence,p_owner,p_transport,'possible-send',p_source,p_record,p_outcome);
 UPDATE tw_dual_fixture.meter SET units=units+1 WHERE namespace_digest=h.namespace_digest;
 IF NOT FOUND THEN RAISE EXCEPTION 'Synthetic meter missing';END IF;
 RETURN p_sequence;
END $observe$;
-- Read-only reference classification. A late response cannot resolve a
-- prior missing response; reconciliation must be a separate observation.
-- This does not verify real provenance, ownership or drainage.
CREATE FUNCTION tw_dual_fixture.lookup_handoff(p_handoff uuid,p_owner uuid,p_transport text) RETURNS text
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $lookup$
 SELECT coalesce((
 SELECT CASE
  WHEN b.kind='excluded-before-send' THEN 'excluded-reference'
  WHEN b.kind IS NULL THEN 'claimed-unknown'
  WHEN (SELECT count(DISTINCT (o.outcome_record_id,o.outcome_digest)) FROM tw_dual_fixture.handoff_observations o
        WHERE o.handoff_id=h.handoff_id AND o.outcome_record_id IS NOT NULL)>1 THEN 'conflict-held'
  WHEN EXISTS(SELECT 1 FROM tw_dual_fixture.handoff_observations o WHERE o.handoff_id=h.handoff_id
       AND o.outcome_record_id IS NOT NULL AND (o.source='reconciliation' OR (o.source='response' AND o.sequence=1)))
       THEN 'outcome-reference'
  ELSE 'send-unknown' END
 FROM tw_dual_fixture.handoffs h LEFT JOIN tw_dual_fixture.handoff_boundaries b USING(handoff_id)
 WHERE h.handoff_id=p_handoff AND h.owner_instance_id=p_owner AND h.transport_digest=p_transport
 ),'unknown')
$lookup$;
REVOKE ALL ON ALL TABLES IN SCHEMA tw_dual_fixture FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tw_dual_fixture FROM PUBLIC;
COMMIT;
