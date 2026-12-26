-- Apply atomically, using the existing guided release procedure for signed routes only.
SET LOCAL lock_timeout='4s';
GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE, SET TRUE GRANTED BY postgres;
DO $release$
DECLARE rpc regprocedure;
BEGIN
 IF NOT EXISTS(SELECT FROM tw_attachment_http_private.user_storage_proof_key WHERE singleton)

 OR NOT EXISTS(SELECT FROM tw_identity.data_intake_gate WHERE singleton AND enabled AND processing_enabled
   AND approval_output_enabled AND staff_output_pages_enabled AND staff_output_transfers_enabled
   AND released_output_pages_enabled AND approval_output_downloads_enabled)
 THEN RAISE EXCEPTION 'Check stage output configuration'; END IF;
 FOREACH rpc IN ARRAY ARRAY[
 'public.tw_user_storage_staff_output_page(text,text)'::regprocedure,
 'public.tw_user_storage_staff_output_command(text,text)'::regprocedure,
 'public.tw_user_storage_output_reserve(text,text)'::regprocedure,
 'public.tw_user_storage_released_output_page(text,text)'::regprocedure,
 'public.tw_user_storage_released_output_target(text,text)'::regprocedure] LOOP
  IF NOT EXISTS(SELECT FROM pg_proc WHERE oid=rpc AND prosecdef AND proowner='tw_attachment_http_owner'::regrole)
   OR has_function_privilege('anon',rpc,'execute') OR has_function_privilege('service_role',rpc,'execute')
  THEN RAISE EXCEPTION 'Unexpected storage permissions';END IF;
  SET LOCAL ROLE tw_attachment_http_owner;
  EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated',rpc);
  RESET ROLE;
  IF NOT has_function_privilege('authenticated',rpc,'execute') THEN RAISE EXCEPTION 'Missing permission'; END IF;
 END LOOP;
END
$release$;
REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;
