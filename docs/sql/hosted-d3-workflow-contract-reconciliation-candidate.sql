-- Inactive D3 exact-key reconciliation. No gate, privilege or signature changes.
-- Apply after the reviewed removal projection candidate, only in isolation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$ BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g WHERE singleton
  AND NOT workflow_owner_serving_enabled AND NOT workflow_attachment_recovery_enabled AND NOT workflow_attachment_removal_enabled
  AND NOT EXISTS(SELECT 1 FROM jsonb_each(to_jsonb(g)) e WHERE e.key ~ '^workflow_.*_enabled
 OR to_regprocedure('tw_identity.workflow_removal_settle_evidence_v1(jsonb)') IS NULL
 OR to_regprocedure('tw_identity.workflow_exact_keys(jsonb,text[])') IS NULL
 THEN RAISE EXCEPTION 'Inactive D3 reconciliation prerequisites required';END IF;
END $guard$;
-- The expected argument describes an exact SET of keys, not a caller's
-- JSON ordering. Sort both arrays with the same deterministic collation.
-- Duplicate, null and multidimensional expected arrays remain invalid.
CREATE OR REPLACE FUNCTION tw_identity.workflow_exact_keys(p jsonb,k text[])
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $keys$
 SELECT CASE WHEN jsonb_typeof(p) IS DISTINCT FROM 'object' OR k IS NULL
  OR coalesce(array_ndims(k),1)<>1 THEN false
 WHEN array_position(k,NULL) IS NOT NULL THEN false
 ELSE coalesce((SELECT array_agg(x ORDER BY x COLLATE "C") FROM jsonb_object_keys(p) x),'{}'::text[])
   =coalesce((SELECT array_agg(x ORDER BY x COLLATE "C") FROM unnest(k) x),'{}'::text[])
 END
$keys$;
-- Self-check in an isolated candidate transaction; no application rows.
DO $check$ BEGIN
 IF tw_identity.workflow_exact_keys('{"a":1,"b":2}'::jsonb,ARRAY['b','a']) IS DISTINCT FROM true
 OR tw_identity.workflow_exact_keys('{}'::jsonb,ARRAY[]::text[]) IS DISTINCT FROM true
 OR tw_identity.workflow_exact_keys('{"a":1,"b":2}'::jsonb,ARRAY['a']) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a','b']) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a','a']) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a',NULL]) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,NULL::text[]) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('["a"]'::jsonb,ARRAY['a']) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY[['a'],['b']]) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys(NULL::jsonb,ARRAY[]::text[]) IS DISTINCT FROM false
 THEN RAISE EXCEPTION 'D3 exact key contract failed';END IF;
END $check$;
COMMIT;
 AND e.value IS DISTINCT FROM 'false'::jsonb))
 OR to_regprocedure('tw_identity.workflow_removal_settle_evidence_v1(jsonb)') IS NULL
 OR to_regprocedure('tw_identity.workflow_exact_keys(jsonb,text[])') IS NULL
 THEN RAISE EXCEPTION 'Inactive D3 reconciliation prerequisites required';END IF;
END $guard$;
-- The expected argument describes an exact SET of keys, not a caller's
-- JSON ordering. Sort both arrays with the same deterministic collation.
-- Duplicate, null and multidimensional expected arrays remain invalid.
CREATE OR REPLACE FUNCTION tw_identity.workflow_exact_keys(p jsonb,k text[])
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $keys$
 SELECT CASE WHEN jsonb_typeof(p) IS DISTINCT FROM 'object' OR k IS NULL
  OR coalesce(array_ndims(k),1)<>1 THEN false
 WHEN array_position(k,NULL) IS NOT NULL THEN false
 ELSE coalesce((SELECT array_agg(x ORDER BY x COLLATE "C") FROM jsonb_object_keys(p) x),'{}'::text[])
   =coalesce((SELECT array_agg(x ORDER BY x COLLATE "C") FROM unnest(k) x),'{}'::text[])
 END
$keys$;
-- Self-check in an isolated candidate transaction; no application rows.
DO $check$ BEGIN
 IF tw_identity.workflow_exact_keys('{"a":1,"b":2}'::jsonb,ARRAY['b','a']) IS DISTINCT FROM true
 OR tw_identity.workflow_exact_keys('{}'::jsonb,ARRAY[]::text[]) IS DISTINCT FROM true
 OR tw_identity.workflow_exact_keys('{"a":1,"b":2}'::jsonb,ARRAY['a']) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a','b']) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a','a']) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY['a',NULL]) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,NULL::text[]) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('["a"]'::jsonb,ARRAY['a']) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys('{"a":1}'::jsonb,ARRAY[['a'],['b']]) IS DISTINCT FROM false
 OR tw_identity.workflow_exact_keys(NULL::jsonb,ARRAY[]::text[]) IS DISTINCT FROM false
 THEN RAISE EXCEPTION 'D3 exact key contract failed';END IF;
END $check$;
COMMIT;
