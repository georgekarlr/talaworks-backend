SET LOCAL lock_timeout='4s';
GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE, SET TRUE GRANTED BY postgres;
DO $release$
DECLARE rpc regprocedure;
BEGIN
 IF NOT EXISTS(SELECT FROM tw_attachment_http_private.user_storage_proof_key WHERE singleton)
 OR NOT EXISTS(SELECT FROM tw_identity.data_intake_gate WHERE singleton AND enabled AND processing_enabled AND attachment_planning_enabled
    AND NOT (byos_enabled OR attachment_cleanup_enabled OR managed_cleanup_worker_enabled OR multipart_sessions_enabled OR staff_output_transfers_enabled))
 OR EXISTS(SELECT FROM tw_identity.attachment_destinations)
 THEN RAISE EXCEPTION 'Verify deployment before enabling first group'; END IF;
 FOREACH rpc IN ARRAY ARRAY[
 'public.tw_user_storage_resolve_scope(text,text)'::regprocedure,
 'public.tw_user_storage_file_control(text,text)'::regprocedure,
 'public.tw_user_storage_file_open(text,text)'::regprocedure,
 'public.tw_user_storage_file_form(text,text)'::regprocedure,
 'public.tw_user_storage_file_create(text,text)'::regprocedure,
 'public.tw_user_storage_file_command(text,text)'::regprocedure,
 'public.tw_user_storage_reserve(text,text)'::regprocedure,
 'public.tw_user_storage_claim_v2(text,text)'::regprocedure,
 'public.tw_user_storage_spend_v2(text,text)'::regprocedure,
 'public.tw_user_storage_observe_single_v2(text,text)'::regprocedure,
 'public.tw_user_storage_unknown_single_v2(text,text)'::regprocedure,
 'public.tw_user_storage_publish_single_v2(text,text)'::regprocedure,
 'public.tw_user_storage_receipt_v2(text,text)'::regprocedure,
 'public.tw_user_storage_read_target(text,text)'::regprocedure] LOOP
  IF NOT EXISTS(SELECT FROM pg_proc WHERE oid=rpc AND prosecdef AND proowner='tw_attachment_http_owner'::regrole)
   OR has_function_privilege('anon',rpc,'execute') OR has_function_privilege('service_role',rpc,'execute')
  THEN RAISE EXCEPTION 'Unexpected storage permissions';END IF;
  SET LOCAL ROLE tw_attachment_http_owner;
  EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated',rpc);
  RESET ROLE;
  IF NOT has_function_privilege('authenticated',rpc,'execute') THEN RAISE EXCEPTION 'Missing permission'; END IF;
 END LOOP;
 INSERT INTO tw_identity.storage_attempt_budget_v2 VALUES(true,128,1000000000);
 INSERT INTO tw_identity.storage_retained_capacity_v2(singleton,enabled,policy_version,acknowledged_at)
 VALUES(true,true,'retained-capacity-v1',clock_timestamp());
 UPDATE tw_identity.data_intake_gate SET attachment_reservations_enabled=true,attachment_transfers_enabled=true,
  attachment_downloads_enabled=true,attachment_pages_enabled=true,draft_attachment_pages_enabled=true,file_lifecycle_enabled=true
 WHERE singleton;
END $release$;
REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;
NOTIFY pgrst,'reload schema';
