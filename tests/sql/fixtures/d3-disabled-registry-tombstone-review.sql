-- Synthetic-only reproduction of the closed 13D15C registry state.
-- Never run against an existing database. No real subject or account credentials.
BEGIN ISOLATION LEVEL READ COMMITTED;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $guard$
DECLARE synthetic constant uuid:='d3000000-0000-4000-8000-000000000001';
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR current_database()<>'postgres'
 OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999
 OR current_setting('tw_review.disposable',true) IS DISTINCT FROM 'd3-fixture-v1'
 OR current_setting('data_directory') !~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$'
 OR current_setting('listen_addresses')<>''
 THEN RAISE EXCEPTION 'Isolated PG17 review required';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.principals,tw_identity.identities,tw_identity.data_intake_gate,auth.users,auth.sessions IN SHARE ROW EXCLUSIVE MODE;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM auth.sessions)
 OR EXISTS(SELECT 1 FROM tw_identity.principals) OR EXISTS(SELECT 1 FROM tw_identity.identities)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_api_login','tw_attachment_cleanup_login') AND rolcanlogin)
 OR pg_has_role('authenticator','tw_attachment_http_transfer','MEMBER') OR pg_has_role('authenticator','tw_attachment_http_cleanup','MEMBER')
 OR has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR has_function_privilege('supabase_auth_admin','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE')
 OR (SELECT count(*) FROM pg_trigger t WHERE NOT t.tgisinternal AND t.tgenabled IN ('O','A') AND
  ((t.tgrelid='tw_attachment_http_private.registry'::regclass AND t.tgname='registry_subject_immutable_v2' AND t.tgtype=31 AND t.tgfoid=to_regprocedure('tw_attachment_http_private.registry_subject_fence_v2()'))
   OR (t.tgrelid='tw_attachment_http_private.registry'::regclass AND t.tgname='registry_subject_no_truncate_v2' AND t.tgtype=34 AND t.tgfoid=to_regprocedure('tw_attachment_http_private.registry_subject_fence_v2()'))
   OR (t.tgrelid='tw_identity.principals'::regclass AND t.tgname='principal_machine_exclusion_v2' AND t.tgtype=23 AND t.tgfoid=to_regprocedure('tw_identity.principal_machine_exclusion_v2()'))))<>3
 THEN RAISE EXCEPTION 'Empty closed subject-isolation fixture required';END IF;
 -- Existing minimal Auth fixture has no login implementation. Seed only a
 -- synthetic local record, no session, password, external Auth or identity.
 INSERT INTO auth.users(id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at)
 VALUES(synthetic,'d3-tombstone@example.invalid',clock_timestamp(),false,NULL,NULL);
 INSERT INTO tw_attachment_http_private.registry(purpose,subject,enabled) VALUES('transfer',synthetic,false);
 IF (SELECT count(*) FROM tw_attachment_http_private.registry)<>1
 OR NOT EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE purpose='transfer' AND subject=synthetic AND enabled=false)
 OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=synthetic AND email='d3-tombstone@example.invalid' AND email_confirmed_at IS NOT NULL AND NOT is_anonymous AND banned_until IS NULL AND deleted_at IS NULL)
 OR EXISTS(SELECT 1 FROM auth.sessions) OR EXISTS(SELECT 1 FROM tw_identity.principals) OR EXISTS(SELECT 1 FROM tw_identity.identities)
 THEN RAISE EXCEPTION 'Disabled synthetic tombstone mismatch';END IF;
 -- Test installed historical fence, not a newly invented bypass. Exact
 -- SQLSTATE and message prevent unrelated exceptions from counting as PASS.
 BEGIN
  UPDATE tw_attachment_http_private.registry SET enabled=true WHERE subject=synthetic;
  RAISE EXCEPTION 'Synthetic activation unexpectedly accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Machine activation unavailable' THEN RAISE;END IF;
 END;
 BEGIN
  DELETE FROM tw_attachment_http_private.registry WHERE subject=synthetic;
  RAISE EXCEPTION 'Synthetic deletion unexpectedly accepted';
 EXCEPTION WHEN serialization_failure THEN
  IF SQLERRM<>'Machine subject history retained' THEN RAISE;END IF;
 END;
 BEGIN
  INSERT INTO tw_identity.principals(id) VALUES(synthetic);
  RAISE EXCEPTION 'Synthetic principal unexpectedly accepted';
 EXCEPTION WHEN insufficient_privilege THEN
  IF SQLERRM<>'Machine subject cannot be an application principal' THEN RAISE;END IF;
 END;
 IF (SELECT count(*) FROM tw_attachment_http_private.registry)<>1 OR NOT EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE subject=synthetic AND purpose='transfer' AND enabled=false)
 OR EXISTS(SELECT 1 FROM tw_identity.principals) THEN RAISE EXCEPTION 'Synthetic fence changed state';END IF;
END $guard$;
COMMIT;
