-- 13D16B: inactive fixed user-session storage wrappers.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate,tw_attachment_http_private.user_storage_proof_key IN SHARE ROW EXCLUSIVE MODE;
 IF EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.user_storage_proof_key)
 OR (SELECT count(*) FROM tw_attachment_http_private.registry)<>1 OR NOT EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE purpose='transfer' AND enabled=false)
 OR pg_has_role('authenticator','tw_attachment_http_transfer','MEMBER') OR pg_has_role('authenticator','tw_attachment_http_cleanup','MEMBER') OR pg_has_role('authenticated','tw_attachment_http_owner','MEMBER')
 OR has_function_privilege('supabase_auth_admin','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_auth_members WHERE roleid='tw_attachment_http_owner'::regrole AND member='postgres'::regrole AND grantor='postgres'::regrole)
 THEN RAISE EXCEPTION 'Inactive foundation required';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.multipart_work_v2(p_actor uuid, p_session uuid, p_manifest jsonb, p_attempt uuid, p_submission uuid, p_draft uuid, p_res uuid, p_case_revision integer, p_revision integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true);
 m text:=current_setting(''tw.runtime_destinations'',true); mc text:=current_setting(''tw.http_machine_claims'',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_work_v2(p_actor,p_session,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: multipart_work_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.publish_multipart_v2(p_actor uuid, p_session uuid, p_manifest jsonb, p_attempt uuid, p_generation text, p_bytes bigint, p_sha256 text, p_mime text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true);
 m text:=current_setting(''tw.runtime_destinations'',true); mc text:=current_setting(''tw.http_machine_claims'',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_publish_multipart_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: publish_multipart_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.receipt_v2(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_draft uuid, p_res uuid, p_case_revision integer, p_revision integer, p_kind text, p_attempt uuid, p_bytes bigint, p_sha256 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true);
 m text:=current_setting(''tw.runtime_destinations'',true); mc text:=current_setting(''tw.http_machine_claims'',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_receipt_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: receipt_v2';END IF;
 IF pg_get_functiondef('tw_identity.require_released_output_runtime()'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_identity.require_released_output_runtime()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception ''Released output pages unavailable'' using errcode=''42501'';end if;
 if session_user=''authenticator'' and current_setting(''role'',true)=''tw_attachment_http_transfer'' then
  null;
 elsif session_user<>''tw_attachment_api_login'' or coalesce(current_setting(''role'',true),'''')<>''tw_attachment_service'' then
  raise exception ''Access denied'' using errcode=''42501'';
 end if;
 select array_agg((m->>''destinationId'')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting(''tw.runtime_destinations'',true),''''),''[]'')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception ''Output runtime unavailable'' using errcode=''42501'';end if;
end
$function$
' THEN RAISE EXCEPTION 'Definition changed: require_released_output_runtime';END IF;
 IF pg_get_functiondef('tw_identity.require_multipart_ledger()'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_identity.require_multipart_ledger()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_sessions_enabled and ((multipart_cleanup_enabled and attachment_cleanup_enabled) or (session_user=''authenticator'' and current_setting(''role'',true)=''tw_attachment_http_transfer'' and tw_identity.storage_retained_capacity_ready_v2(NULL))) for share;
 if not found then raise exception ''Multipart unavailable'' using errcode=''42501'';end if;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: require_multipart_ledger';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.reserve(p_actor uuid, p_session uuid, p_submission uuid, p_manifest jsonb, p_revision integer, p_slot uuid, p_key uuid, p_bytes bigint, p_mime text, p_sha256 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: reserve';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.read_target(p_actor uuid, p_session uuid, p_submission uuid, p_manifest jsonb, p_attachment uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_attachment_read_target(p_submission,p_attachment);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: read_target';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.file_control(p_actor uuid, p_session uuid, p_manifest jsonb, p_org uuid, p_group uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>''destinationId'')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_control(p_org,p_group,ids);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: file_control';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.file_open(p_actor uuid, p_session uuid, p_manifest jsonb, p_org uuid, p_group uuid, p_revision integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>''destinationId'')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_open_file_intake(p_org,p_group,p_revision,true,ids);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: file_open';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.file_form(p_actor uuid, p_session uuid, p_manifest jsonb, p_org uuid, p_group uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>''destinationId'')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_form(p_org,p_group,ids);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: file_form';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.file_create(p_actor uuid, p_session uuid, p_manifest jsonb, p_org uuid, p_group uuid, p_version integer, p_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>''destinationId'')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_create(p_org,p_group,p_version,p_key,ids);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: file_create';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.file_command(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_revision integer, p_command text, p_values jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>''destinationId'')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_command(p_submission,p_revision,p_command,p_values,ids);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: file_command';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.output_reserve(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_draft uuid, p_revision integer, p_slot uuid, p_key uuid, p_bytes bigint, p_mime text, p_sha256 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);

 result:=tw_identity.service_reserve_output_attachment(p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: output_reserve';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.released_output_page(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_after uuid, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_released_output_page(p_submission,p_after,p_limit);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: released_output_page';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.released_output_target(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_attachment uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_released_output_target(p_submission,p_attachment);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: released_output_target';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.staff_output_page(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_case_revision integer, p_revision integer, p_discover boolean, p_after uuid, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_staff_output_page(p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: staff_output_page';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.staff_output_command(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_case_revision integer, p_command jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare original_singular text:=current_setting(''request.jwt.claim'',true); original_claims text:=current_setting(''request.jwt.claims'',true); original_sub text:=current_setting(''request.jwt.claim.sub'',true); original_manifest text:=current_setting(''tw.runtime_destinations'',true); original_machine text:=current_setting(''tw.http_machine_claims'',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(original_singular,''''),nullif(original_claims,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_staff_output_command(p_submission,p_case_revision,p_command);
 perform set_config(''request.jwt.claim'',coalesce(original_singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(original_claims,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(original_sub,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(original_manifest,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(original_machine,''''),true);
 return result;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: staff_output_command';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.lifecycle_preflight(uuid[])'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.lifecycle_preflight(p_destinations uuid[])
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare c jsonb; m jsonb; ids uuid[]; d uuid;
begin
 if session_user<>''authenticator'' or current_setting(''role'',true) is distinct from ''tw_attachment_http_transfer'' then return false;end if;
 c:=nullif(current_setting(''tw.http_machine_claims'',true),'''')::jsonb;
 if c is null or tw_attachment_http_private.machine_claims_ok(''transfer'',c) is distinct from true then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 m:=nullif(current_setting(''tw.runtime_destinations'',true),'''')::jsonb;
 if jsonb_typeof(m) is distinct from ''array'' or jsonb_array_length(m)<>cardinality(p_destinations) then return false;end if;
 select array_agg((x->>''destinationId'')::uuid order by (x->>''destinationId'')::uuid) into ids from jsonb_array_elements(m) x;
 if ids is distinct from (select array_agg(x order by x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or tw_identity.storage_retained_capacity_ready_v2(NULL)) and file_lifecycle_enabled) then return false;end if;
 foreach d in array ids loop
  if tw_identity.runtime_destination_configured(d) is distinct from true
   or (tw_identity.storage_retained_capacity_ready_v2(NULL) and tw_identity.storage_retained_capacity_ready_v2(d) is distinct from true) then return false;end if;
 end loop;
 return true;
exception when invalid_text_representation or invalid_parameter_value then return false;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: lifecycle_preflight';END IF;
 IF pg_get_functiondef('tw_identity.require_staff_output_runtime()'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_identity.require_staff_output_runtime()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception ''Staff output unavailable'' using errcode=''42501'';end if;
 -- The HTTP branch can only enter via the existing machine-context preflight.
 if session_user=''authenticator'' and current_setting(''role'',true)=''tw_attachment_http_transfer'' then
  null;
 elsif session_user<>''tw_attachment_api_login'' or coalesce(current_setting(''role'',true),'''')<>''tw_attachment_service'' then
  raise exception ''Access denied'' using errcode=''42501'';
 end if;
 select array_agg((m->>''destinationId'')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting(''tw.runtime_destinations'',true),''''),''[]'')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception ''Output runtime unavailable'' using errcode=''42501'';end if;
end
$function$
' THEN RAISE EXCEPTION 'Definition changed: require_staff_output_runtime';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.observe_single_v2(p_manifest jsonb, p_attempt uuid, p_operation uuid, p_intent text, p_result text, p_generation text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true); mc text:=current_setting(''tw.http_machine_claims'',true); m text:=current_setting(''tw.runtime_destinations'',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 v:=tw_identity.storage_single_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: observe_single_v2';END IF;
 IF pg_get_functiondef('tw_identity.require_file_lifecycle()'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_identity.require_file_lifecycle()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''''
AS $function$
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or (session_user=''authenticator'' and current_setting(''role'',true)=''tw_attachment_http_transfer'' and tw_identity.storage_retained_capacity_ready_v2(NULL))) and file_lifecycle_enabled) then raise exception ''File intake unavailable'' using errcode=''42501'';end if;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: require_file_lifecycle';END IF;
 IF pg_get_functiondef('tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_identity.attachment_runtime_preflight(p_destinations uuid[])
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare login_name text:=session_user; ok boolean;
begin
 -- HTTP-only candidate branch; legacy login/TLS checks below unchanged.
 if login_name=''authenticator'' and current_setting(''role'',true)=''tw_attachment_http_transfer'' then
  return tw_attachment_http_private.lifecycle_preflight(p_destinations);
 end if;
 if login_name<>''tw_attachment_api_login'' or coalesce(current_setting(''role'',true),'''')<>''tw_attachment_service'' then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit)) then return false;end if;
 if not pg_catalog.pg_has_role(login_name,''tw_attachment_service'',''MEMBER'') or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,''tw_attachment_service'') and pg_catalog.pg_has_role(login_name,r.oid,''MEMBER'')) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then return false;end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in (''tw_identity'',''auth'') and c.relkind in (''r'',''p'',''v'',''m'',''f'') and
 (pg_catalog.has_table_privilege(login_name,c.oid,''SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'') or pg_catalog.has_table_privilege(''tw_attachment_service'',c.oid,''SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER''))) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then return false;end if;
 select count(*)=cardinality(p_destinations) into ok from tw_identity.attachment_destinations where id=any(p_destinations) and tw_identity.runtime_destination_configured(id);
 return coalesce(ok,false);
end
$function$
' THEN RAISE EXCEPTION 'Definition changed: attachment_runtime_preflight';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.claim_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.claim_v2(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_draft uuid, p_res uuid, p_case_revision integer, p_revision integer, p_kind text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true);
 m text:=current_setting(''tw.runtime_destinations'',true); mc text:=current_setting(''tw.http_machine_claims'',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_claim_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: claim_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.multipart_spend_v2(p_actor uuid, p_session uuid, p_manifest jsonb, p_attempt uuid, p_operation uuid, p_sequence integer, p_action text, p_intent text, p_part integer, p_length bigint, p_sha1 text, p_sha256 text, p_provider text, p_parts jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true);
 m text:=current_setting(''tw.runtime_destinations'',true); mc text:=current_setting(''tw.http_machine_claims'',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: multipart_spend_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.multipart_discover_v2(p_actor uuid, p_session uuid, p_manifest jsonb, p_submission uuid, p_draft uuid, p_res uuid, p_case_revision integer, p_revision integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true);
 m text:=current_setting(''tw.runtime_destinations'',true); mc text:=current_setting(''tw.http_machine_claims'',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_discover_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: multipart_discover_v2';END IF;
 IF pg_get_functiondef('tw_identity.require_staff_output_transfer()'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_identity.require_staff_output_transfer()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
begin
 perform tw_identity.require_staff_output_runtime();
 -- A cleanup worker or explicit budget-backed retained mode is required.
 perform 1 from tw_identity.data_intake_gate where singleton and staff_output_transfers_enabled
 and ((staff_output_cleanup_worker_enabled and attachment_cleanup_enabled) or (session_user=''authenticator'' and current_setting(''role'',true)=''tw_attachment_http_transfer'' and tw_identity.storage_retained_capacity_ready_v2(NULL))) for share;
 if not found then raise exception ''Output transfer unavailable'' using errcode=''42501'';end if;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: require_staff_output_transfer';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.spend_v2(p_actor uuid, p_session uuid, p_manifest jsonb, p_attempt uuid, p_operation uuid, p_sequence integer, p_action text, p_intent text, p_part integer, p_length bigint, p_sha1 text, p_sha256 text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true);
 m text:=current_setting(''tw.runtime_destinations'',true); mc text:=current_setting(''tw.http_machine_claims'',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 perform tw_identity.storage_lock_budget_v2();
 if p_action is distinct from ''put'' or not exists(select 1 from tw_identity.storage_attempts_v2 where attempt_id=p_attempt and transfer_kind=''single'') then raise exception ''Single scope denied'' using errcode=''42501'';end if;
 v:=tw_identity.storage_authorized_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: spend_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.unknown_single_v2(p_manifest jsonb, p_attempt uuid, p_operation uuid, p_intent text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true); mc text:=current_setting(''tw.http_machine_claims'',true); m text:=current_setting(''tw.runtime_destinations'',true); a tw_identity.storage_attempts_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>''single'' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or not exists(select 1 from jsonb_array_elements(current_setting(''tw.runtime_destinations'',true)::jsonb) x
 where x->>''destinationId''=a.destination_id::text and x->>''mode''=a.mode and x->>''fingerprint''=a.fingerprint)
 then raise exception ''Scope denied'' using errcode=''42501'';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return true;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: unknown_single_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.publish_single_v2(p_actor uuid, p_session uuid, p_manifest jsonb, p_attempt uuid, p_generation text, p_bytes bigint, p_sha256 text, p_mime text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true);
 m text:=current_setting(''tw.runtime_destinations'',true); mc text:=current_setting(''tw.http_machine_claims'',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_publish_single_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: publish_single_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.unknown_multipart_v2(p_manifest jsonb, p_attempt uuid, p_operation uuid, p_intent text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true); mc text:=current_setting(''tw.http_machine_claims'',true); m text:=current_setting(''tw.runtime_destinations'',true); a tw_identity.storage_attempts_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>''multipart'' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or not exists(select 1 from jsonb_array_elements(current_setting(''tw.runtime_destinations'',true)::jsonb) x
 where x->>''destinationId''=a.destination_id::text and x->>''mode''=a.mode and x->>''fingerprint''=a.fingerprint)
 then raise exception ''Scope denied'' using errcode=''42501'';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return true;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: unknown_multipart_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.observe_multipart_v2(p_manifest jsonb, p_attempt uuid, p_operation uuid, p_intent text, p_result text, p_generation text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''''
AS $function$
declare singular text:=current_setting(''request.jwt.claim'',true); c text:=current_setting(''request.jwt.claims'',true); s text:=current_setting(''request.jwt.claim.sub'',true); mc text:=current_setting(''tw.http_machine_claims'',true); m text:=current_setting(''tw.runtime_destinations'',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok(''transfer'') is distinct from true then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.http_machine_claims'',coalesce(nullif(singular,''''),nullif(c,'''')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 v:=tw_identity.storage_multipart_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);
 perform set_config(''request.jwt.claim'',coalesce(singular,''''),true);
 perform set_config(''request.jwt.claims'',coalesce(c,''''),true);
 perform set_config(''request.jwt.claim.sub'',coalesce(s,''''),true);
 perform set_config(''tw.runtime_destinations'',coalesce(m,''''),true);
 perform set_config(''tw.http_machine_claims'',coalesce(mc,''''),true);
 return v;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: observe_multipart_v2';END IF;
 IF pg_get_functiondef('tw_attachment_http_private.bind_manifest(jsonb,boolean)'::regprocedure) IS DISTINCT FROM 'CREATE OR REPLACE FUNCTION tw_attachment_http_private.bind_manifest(p_manifest jsonb, p_record_only boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''''
AS $function$
declare item jsonb; ids uuid[]:=''{}''; d uuid;
begin
 if current_user<>''tw_attachment_http_owner'' or tw_attachment_http_private.machine_ok(''transfer'') is distinct from true
 or nullif(current_setting(''tw.http_machine_claims'',true),'''')::jsonb is distinct from
 coalesce(nullif(current_setting(''request.jwt.claim'',true),''''),nullif(current_setting(''request.jwt.claims'',true),''''))::jsonb or p_record_only is null then raise exception ''Machine denied'' using errcode=''42501'';end if;
 perform set_config(''tw.runtime_destinations'',''[]'',true);
 if p_manifest is null or jsonb_typeof(p_manifest)<>''array'' then raise exception ''Manifest denied'' using errcode=''42501'';end if;
 if jsonb_array_length(p_manifest) not between 1 and 32 then raise exception ''Manifest denied'' using errcode=''42501'';end if;
 for item in select value from jsonb_array_elements(p_manifest) loop
  if jsonb_typeof(item)<>''object'' then raise exception ''Manifest denied'' using errcode=''42501'';end if;
  if (select array_agg(k order by k) from jsonb_object_keys(item) k) is distinct from array[''destinationId'',''fingerprint'',''mode''] or
  jsonb_typeof(item->''destinationId'') is distinct from ''string'' or (item->>''destinationId'') !~ ''^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'' or
  (item->>''mode'' in (''talaworks_managed'',''byos'')) is not true or jsonb_typeof(item->''fingerprint'') is distinct from ''string'' or (item->>''fingerprint'') !~ ''^[a-f0-9]{64}$'' then raise exception ''Manifest denied'' using errcode=''42501'';end if;
  d:=(item->>''destinationId'')::uuid;
  if d=any(ids) or tw_identity.physical_binding_matches(d,item->>''mode'',item->>''fingerprint'') is distinct from true then raise exception ''Manifest denied'' using errcode=''42501'';end if;
  ids:=array_append(ids,d);
 end loop;
 perform set_config(''tw.runtime_destinations'',p_manifest::text,true);
 if not p_record_only then
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or tw_identity.storage_retained_capacity_ready_v2(NULL))) then raise exception ''Runtime unavailable'' using errcode=''42501'';end if;
  foreach d in array ids loop
   if tw_identity.runtime_destination_configured(d) is distinct from true
   or (tw_identity.storage_retained_capacity_ready_v2(NULL) and tw_identity.storage_retained_capacity_ready_v2(d) is distinct from true) then raise exception ''Runtime unavailable'' using errcode=''42501'';end if;
  end loop;
 end if;
end $function$
' THEN RAISE EXCEPTION 'Definition changed: bind_manifest';END IF;
END $preflight$;
CREATE FUNCTION tw_attachment_http_private.user_storage_context_ok()
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE k bytea;tag text;expected bytea;received bytea;delta integer:=0;i integer;c jsonb;tx text;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated' THEN RETURN false;END IF;
 c:=auth.jwt();tx:=pg_current_xact_id_if_assigned()::text;tag:=current_setting('tw.user_storage_context',true);
 IF tx IS NULL OR tag IS NULL OR tag!~'^[a-f0-9]{64}$' OR c->>'sub' IS DISTINCT FROM auth.uid()::text OR c->>'session_id' IS NULL OR c->>'role' IS DISTINCT FROM 'authenticated' THEN RETURN false;END IF;
 SELECT key_material INTO k FROM tw_attachment_http_private.user_storage_proof_key WHERE singleton;
 IF k IS NULL THEN RETURN false;END IF;
 expected:=extensions.hmac(convert_to('talaworks-user-storage-context-v1'||chr(10)||tx||':'||(c->>'sub')||':'||(c->>'session_id'),'UTF8'),k,'sha256');
 received:=decode(tag,'hex');
 FOR i IN 0..31 LOOP delta:=delta | (get_byte(expected,i) # get_byte(received,i));END LOOP;
 RETURN delta=0;
END $f$;
CREATE FUNCTION tw_attachment_http_private.begin_user_storage_call(p_operation text,p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE e jsonb;k bytea;tx text;
BEGIN
 e:=tw_attachment_http_private.authorize_user_storage_call(p_operation,p_envelope,p_signature);
 IF auth.jwt()->>'sub' IS DISTINCT FROM e->>'actorId'
 OR nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'session_id' IS DISTINCT FROM e->>'sessionId'
 OR nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub' IS DISTINCT FROM e->>'actorId'
 THEN RAISE EXCEPTION 'Storage identity mismatch' USING errcode='42501';END IF;
 SELECT key_material INTO STRICT k FROM tw_attachment_http_private.user_storage_proof_key WHERE singleton;
 tx:=pg_current_xact_id_if_assigned()::text;
 IF tx IS NULL THEN RAISE EXCEPTION 'Storage transaction missing' USING errcode='42501';END IF;
 PERFORM set_config('tw.user_storage_context',encode(extensions.hmac(convert_to('talaworks-user-storage-context-v1'||chr(10)||tx||':'||(e->>'actorId')||':'||(e->>'sessionId'),'UTF8'),k,'sha256'),'hex'),true);
 RETURN e;
END $f$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_storage_context_ok(),tw_attachment_http_private.begin_user_storage_call(text,text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT EXECUTE ON FUNCTION tw_attachment_http_private.user_storage_context_ok(),tw_attachment_http_private.begin_user_storage_call(text,text,text) TO tw_attachment_http_owner;
GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_owner;
CREATE FUNCTION tw_attachment_http_private.bind_user_manifest(p_manifest jsonb, p_record_only boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare item jsonb; ids uuid[]:='{}'; d uuid;
begin
 if current_user<>'tw_attachment_http_owner' or tw_attachment_http_private.user_storage_context_ok() is distinct from true or p_record_only is null then raise exception 'Storage authorization denied' using errcode='42501';end if;
 perform set_config('tw.runtime_destinations','[]',true);
 if p_manifest is null or jsonb_typeof(p_manifest)<>'array' then raise exception 'Manifest denied' using errcode='42501';end if;
 if jsonb_array_length(p_manifest) not between 1 and 32 then raise exception 'Manifest denied' using errcode='42501';end if;
 for item in select value from jsonb_array_elements(p_manifest) loop
  if jsonb_typeof(item)<>'object' then raise exception 'Manifest denied' using errcode='42501';end if;
  if (select array_agg(k order by k) from jsonb_object_keys(item) k) is distinct from array['destinationId','fingerprint','mode'] or
  jsonb_typeof(item->'destinationId') is distinct from 'string' or (item->>'destinationId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
  (item->>'mode' in ('talaworks_managed','byos')) is not true or jsonb_typeof(item->'fingerprint') is distinct from 'string' or (item->>'fingerprint') !~ '^[a-f0-9]{64}$' then raise exception 'Manifest denied' using errcode='42501';end if;
  d:=(item->>'destinationId')::uuid;
  if d=any(ids) or tw_identity.physical_binding_matches(d,item->>'mode',item->>'fingerprint') is distinct from true then raise exception 'Manifest denied' using errcode='42501';end if;
  ids:=array_append(ids,d);
 end loop;
 perform set_config('tw.runtime_destinations',p_manifest::text,true);
 if not p_record_only then
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or tw_identity.storage_retained_capacity_ready_v2(NULL))) then raise exception 'Runtime unavailable' using errcode='42501';end if;
  foreach d in array ids loop
   if tw_identity.runtime_destination_configured(d) is distinct from true
   or (tw_identity.storage_retained_capacity_ready_v2(NULL) and tw_identity.storage_retained_capacity_ready_v2(d) is distinct from true) then raise exception 'Runtime unavailable' using errcode='42501';end if;
  end loop;
 end if;
end $function$
;
REVOKE ALL ON FUNCTION tw_attachment_http_private.bind_user_manifest(jsonb,boolean) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.bind_user_manifest(jsonb,boolean) OWNER TO tw_attachment_http_owner;
SET LOCAL ROLE tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION tw_attachment_http_private.lifecycle_preflight(p_destinations uuid[])
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c jsonb; m jsonb; ids uuid[]; d uuid;
begin
 if not tw_attachment_http_private.user_storage_context_ok() then
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'tw_attachment_http_transfer' then return false;end if;
 c:=nullif(current_setting('tw.http_machine_claims',true),'')::jsonb;
 if c is null or tw_attachment_http_private.machine_claims_ok('transfer',c) is distinct from true then return false;end if;
 end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 m:=nullif(current_setting('tw.runtime_destinations',true),'')::jsonb;
 if jsonb_typeof(m) is distinct from 'array' or jsonb_array_length(m)<>cardinality(p_destinations) then return false;end if;
 select array_agg((x->>'destinationId')::uuid order by (x->>'destinationId')::uuid) into ids from jsonb_array_elements(m) x;
 if ids is distinct from (select array_agg(x order by x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or tw_identity.storage_retained_capacity_ready_v2(NULL)) and file_lifecycle_enabled) then return false;end if;
 foreach d in array ids loop
  if tw_identity.runtime_destination_configured(d) is distinct from true
   or (tw_identity.storage_retained_capacity_ready_v2(NULL) and tw_identity.storage_retained_capacity_ready_v2(d) is distinct from true) then return false;end if;
 end loop;
 return true;
exception when invalid_text_representation or invalid_parameter_value then return false;
end $function$
;
RESET ROLE;
CREATE OR REPLACE FUNCTION tw_identity.attachment_runtime_preflight(p_destinations uuid[])
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare login_name text:=session_user; ok boolean;
begin
 -- HTTP-only candidate branch; legacy login/TLS checks below unchanged.
 if ((login_name='authenticator' and current_setting('role',true)='tw_attachment_http_transfer') or tw_attachment_http_private.user_storage_context_ok()) then
  return tw_attachment_http_private.lifecycle_preflight(p_destinations);
 end if;
 if login_name<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit)) then return false;end if;
 if not pg_catalog.pg_has_role(login_name,'tw_attachment_service','MEMBER') or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_service') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER')) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then return false;end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then return false;end if;
 select count(*)=cardinality(p_destinations) into ok from tw_identity.attachment_destinations where id=any(p_destinations) and tw_identity.runtime_destination_configured(id);
 return coalesce(ok,false);
end
$function$
;
CREATE OR REPLACE FUNCTION tw_identity.require_file_lifecycle()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or (((session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer') or tw_attachment_http_private.user_storage_context_ok()) and tw_identity.storage_retained_capacity_ready_v2(NULL))) and file_lifecycle_enabled) then raise exception 'File intake unavailable' using errcode='42501';end if;
end $function$
;
CREATE OR REPLACE FUNCTION tw_identity.require_multipart_ledger()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_sessions_enabled and ((multipart_cleanup_enabled and attachment_cleanup_enabled) or (((session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer') or tw_attachment_http_private.user_storage_context_ok()) and tw_identity.storage_retained_capacity_ready_v2(NULL))) for share;
 if not found then raise exception 'Multipart unavailable' using errcode='42501';end if;
end $function$
;
CREATE OR REPLACE FUNCTION tw_identity.require_staff_output_transfer()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform tw_identity.require_staff_output_runtime();
 -- A cleanup worker or explicit budget-backed retained mode is required.
 perform 1 from tw_identity.data_intake_gate where singleton and staff_output_transfers_enabled
 and ((staff_output_cleanup_worker_enabled and attachment_cleanup_enabled) or (((session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer') or tw_attachment_http_private.user_storage_context_ok()) and tw_identity.storage_retained_capacity_ready_v2(NULL))) for share;
 if not found then raise exception 'Output transfer unavailable' using errcode='42501';end if;
end $function$
;
CREATE OR REPLACE FUNCTION tw_identity.require_released_output_runtime()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception 'Released output pages unavailable' using errcode='42501';end if;
 if ((session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer') or tw_attachment_http_private.user_storage_context_ok()) then
  null;
 elsif session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then
  raise exception 'Access denied' using errcode='42501';
 end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end
$function$
;
CREATE OR REPLACE FUNCTION tw_identity.require_staff_output_runtime()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 -- The HTTP branch can only enter via the existing machine-context preflight.
 if ((session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer') or tw_attachment_http_private.user_storage_context_ok()) then
  null;
 elsif session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then
  raise exception 'Access denied' using errcode='42501';
 end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end
$function$
;

CREATE FUNCTION tw_attachment_http_private.user_reserve(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_submission uuid; p_manifest jsonb; p_revision integer; p_slot uuid; p_key uuid; p_bytes bigint; p_mime text; p_sha256 text; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_reserve',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_bytes,p_key,p_manifest,p_mime,p_revision,p_sha256,p_slot,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_submission,q.p_manifest,q.p_revision,q.p_slot,q.p_key,q.p_bytes,q.p_mime,q.p_sha256 INTO p_submission,p_manifest,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256 FROM jsonb_to_record(e->'payload') AS q(p_submission uuid,p_manifest jsonb,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 result:=tw_identity.service_reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_reserve(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_reserve(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_read_target(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_submission uuid; p_manifest jsonb; p_attachment uuid; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_read_target',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attachment,p_manifest,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_submission,q.p_manifest,q.p_attachment INTO p_submission,p_manifest,p_attachment FROM jsonb_to_record(e->'payload') AS q(p_submission uuid,p_manifest jsonb,p_attachment uuid);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 result:=tw_identity.service_attachment_read_target(p_submission,p_attachment);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_read_target(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_read_target(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_file_control(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_org uuid; p_group uuid; ids uuid[]; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_file_control',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_group,p_manifest,p_org' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_org,q.p_group INTO p_manifest,p_org,p_group FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_org uuid,p_group uuid);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_control(p_org,p_group,ids);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_file_control(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_file_control(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_file_open(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_org uuid; p_group uuid; p_revision integer; ids uuid[]; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_file_open',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_group,p_manifest,p_org,p_revision' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_org,q.p_group,q.p_revision INTO p_manifest,p_org,p_group,p_revision FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_org uuid,p_group uuid,p_revision integer);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_open_file_intake(p_org,p_group,p_revision,true,ids);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_file_open(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_file_open(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_file_form(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_org uuid; p_group uuid; ids uuid[]; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_file_form',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_group,p_manifest,p_org' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_org,q.p_group INTO p_manifest,p_org,p_group FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_org uuid,p_group uuid);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_form(p_org,p_group,ids);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_file_form(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_file_form(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_file_create(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_org uuid; p_group uuid; p_version integer; p_key uuid; ids uuid[]; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_file_create',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_group,p_key,p_manifest,p_org,p_version' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_org,q.p_group,q.p_version,q.p_key INTO p_manifest,p_org,p_group,p_version,p_key FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_org uuid,p_group uuid,p_version integer,p_key uuid);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_create(p_org,p_group,p_version,p_key,ids);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_file_create(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_file_create(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_file_command(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_revision integer; p_command text; p_values jsonb; ids uuid[]; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_file_command',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_command,p_manifest,p_revision,p_submission,p_values' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_revision,q.p_command,q.p_values INTO p_manifest,p_submission,p_revision,p_command,p_values FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_revision integer,p_command text,p_values jsonb);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_command(p_submission,p_revision,p_command,p_values,ids);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_file_command(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_file_command(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_output_reserve(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_draft uuid; p_revision integer; p_slot uuid; p_key uuid; p_bytes bigint; p_mime text; p_sha256 text; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_output_reserve',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_bytes,p_draft,p_key,p_manifest,p_mime,p_revision,p_sha256,p_slot,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_draft,q.p_revision,q.p_slot,q.p_key,q.p_bytes,q.p_mime,q.p_sha256 INTO p_manifest,p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256 FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);

 result:=tw_identity.service_reserve_output_attachment(p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_output_reserve(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_output_reserve(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_released_output_page(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_after uuid; p_limit integer; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_released_output_page',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_after,p_limit,p_manifest,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_after,q.p_limit INTO p_manifest,p_submission,p_after,p_limit FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_after uuid,p_limit integer);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 result:=tw_identity.service_released_output_page(p_submission,p_after,p_limit);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_released_output_page(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_released_output_page(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_released_output_target(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_attachment uuid; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_released_output_target',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attachment,p_manifest,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_attachment INTO p_manifest,p_submission,p_attachment FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_attachment uuid);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 result:=tw_identity.service_released_output_target(p_submission,p_attachment);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_released_output_target(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_released_output_target(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_staff_output_page(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_case_revision integer; p_revision integer; p_discover boolean; p_after uuid; p_limit integer; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_staff_output_page',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_after,p_case_revision,p_discover,p_limit,p_manifest,p_revision,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_case_revision,q.p_revision,q.p_discover,q.p_after,q.p_limit INTO p_manifest,p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_case_revision integer,p_revision integer,p_discover boolean,p_after uuid,p_limit integer);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 result:=tw_identity.service_staff_output_page(p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_staff_output_page(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_staff_output_page(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_staff_output_command(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_case_revision integer; p_command jsonb; result jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_staff_output_command',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_case_revision,p_command,p_manifest,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_case_revision,q.p_command INTO p_manifest,p_submission,p_case_revision,p_command FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_case_revision integer,p_command jsonb);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 result:=tw_identity.service_staff_output_command(p_submission,p_case_revision,p_command);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN result;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_staff_output_command(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_staff_output_command(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_claim_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_draft uuid; p_res uuid; p_case_revision integer; p_revision integer; p_kind text; v jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_claim',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_case_revision,p_draft,p_kind,p_manifest,p_res,p_revision,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_draft,q.p_res,q.p_case_revision,q.p_revision,q.p_kind INTO p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 v:=tw_identity.storage_claim_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_claim_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_claim_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_spend_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_operation uuid; p_sequence integer; p_action text; p_intent text; p_part integer; p_length bigint; p_sha1 text; p_sha256 text; v boolean;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_spend',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_action,p_attempt,p_intent,p_length,p_manifest,p_operation,p_part,p_sequence,p_sha1,p_sha256' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_operation,q.p_sequence,q.p_action,q.p_intent,q.p_part,q.p_length,q.p_sha1,q.p_sha256 INTO p_manifest,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256 FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 perform tw_identity.storage_lock_budget_v2();
 if p_action is distinct from 'put' or not exists(select 1 from tw_identity.storage_attempts_v2 where attempt_id=p_attempt and transfer_kind='single') then raise exception 'Single scope denied' using errcode='42501';end if;
 v:=tw_identity.storage_authorized_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_spend_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_spend_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_observe_single_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_operation uuid; p_intent text; p_result text; p_generation text; v boolean;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_observe_single',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attempt,p_generation,p_intent,p_manifest,p_operation,p_result' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_operation,q.p_intent,q.p_result,q.p_generation INTO p_manifest,p_attempt,p_operation,p_intent,p_result,p_generation FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,true);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 z WHERE z.attempt_id=p_attempt AND z.actor_id=p_actor AND z.session_id=p_session) THEN RAISE EXCEPTION 'Observation scope denied' USING errcode='42501';END IF;
 v:=tw_identity.storage_single_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_observe_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_observe_single_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_unknown_single_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_operation uuid; p_intent text; a tw_identity.storage_attempts_v2%rowtype;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_unknown_single',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attempt,p_intent,p_manifest,p_operation' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_operation,q.p_intent INTO p_manifest,p_attempt,p_operation,p_intent FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,true);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 z WHERE z.attempt_id=p_attempt AND z.actor_id=p_actor AND z.session_id=p_session) THEN RAISE EXCEPTION 'Observation scope denied' USING errcode='42501';END IF;
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Scope denied' using errcode='42501';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN true;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_unknown_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_unknown_single_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_publish_single_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_generation text; p_bytes bigint; p_sha256 text; p_mime text; v jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_publish_single',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attempt,p_bytes,p_generation,p_manifest,p_mime,p_sha256' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_generation,q.p_bytes,q.p_sha256,q.p_mime INTO p_manifest,p_attempt,p_generation,p_bytes,p_sha256,p_mime FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 v:=tw_identity.storage_publish_single_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_publish_single_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_publish_single_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_receipt_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_draft uuid; p_res uuid; p_case_revision integer; p_revision integer; p_kind text; p_attempt uuid; p_bytes bigint; p_sha256 text; v jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_receipt',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attempt,p_bytes,p_case_revision,p_draft,p_kind,p_manifest,p_res,p_revision,p_sha256,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_draft,q.p_res,q.p_case_revision,q.p_revision,q.p_kind,q.p_attempt,q.p_bytes,q.p_sha256 INTO p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256 FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 v:=tw_identity.storage_receipt_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_receipt_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_receipt_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_multipart_discover_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_submission uuid; p_draft uuid; p_res uuid; p_case_revision integer; p_revision integer; v jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_multipart_discover',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_case_revision,p_draft,p_manifest,p_res,p_revision,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_submission,q.p_draft,q.p_res,q.p_case_revision,q.p_revision INTO p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 v:=tw_identity.storage_multipart_discover_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_multipart_discover_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_multipart_discover_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_multipart_work_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_submission uuid; p_draft uuid; p_res uuid; p_case_revision integer; p_revision integer; v jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_multipart_work',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attempt,p_case_revision,p_draft,p_manifest,p_res,p_revision,p_submission' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_submission,q.p_draft,q.p_res,q.p_case_revision,q.p_revision INTO p_manifest,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 v:=tw_identity.storage_multipart_work_v2(p_actor,p_session,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_multipart_work_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_multipart_work_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_multipart_spend_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_operation uuid; p_sequence integer; p_action text; p_intent text; p_part integer; p_length bigint; p_sha1 text; p_sha256 text; p_provider text; p_parts jsonb; v boolean;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_multipart_spend',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_action,p_attempt,p_intent,p_length,p_manifest,p_operation,p_part,p_parts,p_provider,p_sequence,p_sha1,p_sha256' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_operation,q.p_sequence,q.p_action,q.p_intent,q.p_part,q.p_length,q.p_sha1,q.p_sha256,q.p_provider,q.p_parts INTO p_manifest,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 v:=tw_identity.storage_multipart_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_multipart_spend_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_multipart_spend_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_observe_multipart_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_operation uuid; p_intent text; p_result text; p_generation text; v boolean;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_multipart_observe',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attempt,p_generation,p_intent,p_manifest,p_operation,p_result' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_operation,q.p_intent,q.p_result,q.p_generation INTO p_manifest,p_attempt,p_operation,p_intent,p_result,p_generation FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,true);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 z WHERE z.attempt_id=p_attempt AND z.actor_id=p_actor AND z.session_id=p_session) THEN RAISE EXCEPTION 'Observation scope denied' USING errcode='42501';END IF;
 v:=tw_identity.storage_multipart_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_observe_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_observe_multipart_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_unknown_multipart_v2(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_operation uuid; p_intent text; a tw_identity.storage_attempts_v2%rowtype;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_multipart_unknown',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attempt,p_intent,p_manifest,p_operation' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_operation,q.p_intent INTO p_manifest,p_attempt,p_operation,p_intent FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,true);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 z WHERE z.attempt_id=p_attempt AND z.actor_id=p_actor AND z.session_id=p_session) THEN RAISE EXCEPTION 'Observation scope denied' USING errcode='42501';END IF;
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'multipart' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Scope denied' using errcode='42501';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN true;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_unknown_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_unknown_multipart_v2(text,text) OWNER TO tw_attachment_http_owner;

CREATE FUNCTION tw_attachment_http_private.user_publish_multipart_v2(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $user$
DECLARE e jsonb; p_actor uuid; p_session uuid; old_context text:=current_setting('tw.user_storage_context',true);old_manifest text:=current_setting('tw.runtime_destinations',true);p_manifest jsonb; p_attempt uuid; p_generation text; p_bytes bigint; p_sha256 text; p_mime text; v jsonb;
BEGIN
 e:=tw_attachment_http_private.begin_user_storage_call('tw_attachment_http_v2_multipart_publish',p_envelope,p_signature);
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e->'payload') k) IS DISTINCT FROM 'p_attempt,p_bytes,p_generation,p_manifest,p_mime,p_sha256' THEN RAISE EXCEPTION 'Storage argument scope denied' USING errcode='42501';END IF;
 p_actor:=(e->>'actorId')::uuid;p_session:=(e->>'sessionId')::uuid;
 SELECT q.p_manifest,q.p_attempt,q.p_generation,q.p_bytes,q.p_sha256,q.p_mime INTO p_manifest,p_attempt,p_generation,p_bytes,p_sha256,p_mime FROM jsonb_to_record(e->'payload') AS q(p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text);
 perform tw_attachment_http_private.bind_user_manifest(p_manifest,false);
 v:=tw_identity.storage_publish_multipart_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);

 PERFORM set_config('tw.runtime_destinations',coalesce(old_manifest,''),true);
 PERFORM set_config('tw.user_storage_context',coalesce(old_context,''),true);
 RETURN v;
 -- This exception block forms a subtransaction. On error, PostgreSQL
 -- rolls back its data and local configuration changes before rethrowing.
 EXCEPTION WHEN OTHERS THEN RAISE;
END $user$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_publish_multipart_v2(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
ALTER FUNCTION tw_attachment_http_private.user_publish_multipart_v2(text,text) OWNER TO tw_attachment_http_owner;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_owner;
REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;
