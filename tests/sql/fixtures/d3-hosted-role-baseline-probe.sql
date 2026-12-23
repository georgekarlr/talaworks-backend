-- Read-only compatibility checkpoint after 13D10A and before 13D10B.
-- Never create or rewrite grantor memberships to satisfy historical predicates.
BEGIN READ ONLY;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $review$
DECLARE candidate oid[]; installer oid; platform oid;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR current_database()<>'postgres'
 OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR current_setting('listen_addresses')<>''
 THEN RAISE EXCEPTION 'Isolated PG17 review required';END IF;
 SELECT oid INTO STRICT installer FROM pg_roles WHERE rolname='postgres';
 SELECT oid INTO STRICT platform FROM pg_roles WHERE rolname='supabase_admin';
 SELECT array_agg(oid ORDER BY oid) INTO candidate FROM pg_roles
 WHERE rolname IN ('tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner');
 IF coalesce(cardinality(candidate),0)<>4
 OR EXISTS(SELECT 1 FROM pg_roles WHERE oid=ANY(candidate) AND (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
 OR (SELECT count(*) FROM pg_auth_members m WHERE m.roleid=ANY(candidate))<>4
 OR (SELECT count(*) FROM pg_auth_members m WHERE m.roleid=ANY(candidate) AND m.member=installer AND m.grantor=platform AND m.admin_option AND NOT m.inherit_option AND NOT m.set_option)<>4
 OR EXISTS(SELECT 1 FROM pg_auth_members m WHERE m.member=ANY(candidate))
 THEN RAISE EXCEPTION 'Historical hosted grantor baseline not reproduced; stop without changing memberships';END IF;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Closed foundation required';END IF;
END $review$;
ROLLBACK;
