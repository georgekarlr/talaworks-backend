-- REVIEW ONLY: execute in a separately authorized migration transaction.
-- Preserve the event trigger and internal service grant; no application gate changes.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $rls_review$
DECLARE
 helper pg_catalog.pg_proc%ROWTYPE;
 trigger_before jsonb;
 gates_before jsonb;
 expected_acl text[]:=ARRAY['service_role','authenticated','postgres','PUBLIC','anon'];
 actual_acl text[];
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN
  RAISE EXCEPTION 'Closed administrator review required' USING errcode='42501';END IF;
 LOCK TABLE tw_identity.data_intake_gate IN SHARE ROW EXCLUSIVE MODE;
 IF (SELECT count(*) FROM tw_identity.data_intake_gate)<>1
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$')
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value IS DISTINCT FROM 'false'::jsonb)
 THEN RAISE EXCEPTION 'Closed gate baseline required' USING errcode='42501';END IF;
 SELECT to_jsonb(g) INTO STRICT gates_before FROM tw_identity.data_intake_gate g;
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='rls_auto_enable')<>1 THEN
  RAISE EXCEPTION 'Unexpected event helper inventory' USING errcode='40001';END IF;
 SELECT * INTO STRICT helper FROM pg_proc WHERE oid=to_regprocedure('public.rls_auto_enable()');
 IF pg_get_userbyid(helper.proowner)<>'postgres' OR helper.prorettype<>'event_trigger'::regtype OR NOT helper.prosecdef
 OR helper.proconfig IS DISTINCT FROM ARRAY['search_path=pg_catalog']::text[]
 OR md5(pg_get_functiondef(helper.oid))<>'846ec2fbff751d24b890656d63c3a9bf'
 OR EXISTS(SELECT 1 FROM pg_depend WHERE classid='pg_proc'::regclass AND objid=helper.oid AND deptype='e')
 THEN RAISE EXCEPTION 'Event helper baseline mismatch' USING errcode='40001';END IF;
 SELECT array_agg(CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee)::text END)
 INTO actual_acl FROM aclexplode(coalesce(helper.proacl,acldefault('f',helper.proowner))) a
 WHERE a.privilege_type='EXECUTE' AND a.grantor=helper.proowner AND NOT a.is_grantable;
 -- ACL identity is a set, not a locale-dependent ordering. Exact count
 -- and the grantor/privilege/grant-option filter still reject duplicates,
 -- missing entries and additional permissions.
 IF (actual_acl @> expected_acl AND actual_acl <@ expected_acl AND cardinality(actual_acl)=cardinality(expected_acl)) IS NOT TRUE
 OR (SELECT count(*) FROM aclexplode(coalesce(helper.proacl,acldefault('f',helper.proowner))))<>5
 OR NOT has_function_privilege('anon',helper.oid,'EXECUTE') OR NOT has_function_privilege('authenticated',helper.oid,'EXECUTE')
 THEN RAISE EXCEPTION 'Event helper ACL mismatch' USING errcode='40001';END IF;
 SELECT to_jsonb(e) INTO STRICT trigger_before FROM pg_event_trigger e WHERE e.evtfoid=helper.oid;
 IF NOT EXISTS(SELECT 1 FROM pg_event_trigger e WHERE e.evtfoid=helper.oid AND e.evtname='ensure_rls'
 AND e.evtevent='ddl_command_end' AND e.evtenabled='O' AND e.evtowner=helper.proowner
 AND cardinality(e.evttags)=3 AND e.evttags @> ARRAY['CREATE TABLE','CREATE TABLE AS','SELECT INTO']::text[])
 THEN RAISE EXCEPTION 'Event trigger binding mismatch' USING errcode='40001';END IF;
 REVOKE EXECUTE ON FUNCTION public.rls_auto_enable() FROM PUBLIC,anon,authenticated RESTRICT;
 IF has_function_privilege('anon',helper.oid,'EXECUTE') OR has_function_privilege('authenticated',helper.oid,'EXECUTE')
 OR NOT has_function_privilege('service_role',helper.oid,'EXECUTE')
 OR (SELECT count(*) FROM pg_proc p CROSS JOIN LATERAL aclexplode(p.proacl) a WHERE p.oid=helper.oid AND a.privilege_type='EXECUTE' AND a.grantor=helper.proowner AND NOT a.is_grantable AND a.grantee IN (helper.proowner,'service_role'::regrole))<>2
 OR (SELECT count(*) FROM pg_proc p CROSS JOIN LATERAL aclexplode(p.proacl) a WHERE p.oid=helper.oid)<>2
 OR (SELECT to_jsonb(p)-'proacl' FROM pg_proc p WHERE p.oid=helper.oid) IS DISTINCT FROM (to_jsonb(helper)-'proacl')
 OR (SELECT to_jsonb(e) FROM pg_event_trigger e WHERE e.evtfoid=helper.oid) IS DISTINCT FROM trigger_before
 OR (SELECT to_jsonb(g) FROM tw_identity.data_intake_gate g) IS DISTINCT FROM gates_before
 THEN RAISE EXCEPTION 'Event helper postcondition failed' USING errcode='40001';END IF;
END $rls_review$;
