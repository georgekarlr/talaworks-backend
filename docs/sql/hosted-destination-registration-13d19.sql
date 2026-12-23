-- 13D19: administrator-only, disabled destination registration.
-- No provider credentials, payment entitlement, external grant or activation.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
CREATE FUNCTION tw_identity.register_canonical_destination_v3(
 p_org uuid,p_group uuid,p_destination uuid,p_mode text,p_label text,
 p_quota_bytes bigint,p_fingerprint text,p_attempts integer,p_held_bytes bigint,
 p_global_attempts integer,p_global_bytes bigint)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $register$
DECLARE budget tw_identity.storage_attempt_budget_v2%rowtype;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Storage administrator required' USING errcode='42501';END IF;
 IF p_org IS NULL OR p_group IS NULL OR p_destination IS NULL OR p_mode IS NULL OR p_mode NOT IN ('talaworks_managed','byos') OR p_label IS NULL OR p_label<>btrim(p_label) OR char_length(p_label) NOT BETWEEN 1 AND 80 OR p_label~'[[:cntrl:]]'
 OR p_fingerprint IS NULL OR p_fingerprint!~'^[a-f0-9]{64}$'
 OR p_quota_bytes IS NULL OR p_quota_bytes NOT BETWEEN 1 AND 9007199254740991
 OR p_attempts IS NULL OR p_attempts NOT BETWEEN 1 AND 1024 OR p_held_bytes IS NULL OR p_held_bytes NOT BETWEEN 1 AND 10737418240
 OR p_global_attempts IS NULL OR p_global_attempts NOT BETWEEN 1 AND 1024 OR p_global_bytes IS NULL OR p_global_bytes NOT BETWEEN 1 AND 10737418240
 OR p_attempts>p_global_attempts OR p_held_bytes>p_global_bytes OR p_held_bytes>p_quota_bytes
 THEN RAISE EXCEPTION 'Invalid destination registration' USING errcode='22023';END IF;
 LOCK TABLE tw_identity.data_intake_gate IN SHARE MODE;
 IF EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE enabled)
 OR pg_has_role('authenticator','tw_attachment_http_transfer','MEMBER')
 OR pg_has_role('authenticator','tw_attachment_http_cleanup','MEMBER')
 OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2 WHERE enabled)
 THEN RAISE EXCEPTION 'Inactive registration only' USING errcode='42501';END IF;
 LOCK TABLE tw_identity.storage_attempt_budget_v2 IN SHARE ROW EXCLUSIVE MODE;
 PERFORM 1 FROM tw_identity.organizations o WHERE o.id=p_org AND o.status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Organization unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.groups g WHERE g.org_id=p_org AND g.id=p_group AND g.status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Group unavailable' USING errcode='42501';END IF;
 SELECT * INTO budget FROM tw_identity.storage_attempt_budget_v2 WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN
  INSERT INTO tw_identity.storage_attempt_budget_v2(singleton,max_held_attempts,max_held_bytes) VALUES(true,p_global_attempts,p_global_bytes);
 ELSIF budget.max_held_attempts<>p_global_attempts OR budget.max_held_bytes<>p_global_bytes THEN
  RAISE EXCEPTION 'Existing application budget differs; do not replace' USING errcode='23514';
 END IF;
 -- Insert only. Existing scope, history and credentials are never replaced.
 INSERT INTO tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes,enabled,verified_at)
 VALUES(p_destination,p_org,p_group,p_mode,p_label,p_quota_bytes,false,NULL);
 IF p_mode='byos' THEN
  INSERT INTO tw_identity.byos_destination_bindings(destination_id,provider,fingerprint) VALUES(p_destination,'b2_native_v4',p_fingerprint);
 ELSE
  INSERT INTO tw_identity.managed_destination_bindings(destination_id,provider,fingerprint) VALUES(p_destination,'b2_native_v4',p_fingerprint);
 END IF;
 INSERT INTO tw_identity.storage_destination_budget_v2(destination_id,max_held_attempts,max_held_bytes) VALUES(p_destination,p_attempts,p_held_bytes);
END $register$;
REVOKE ALL ON FUNCTION tw_identity.register_canonical_destination_v3(uuid,uuid,uuid,text,text,bigint,text,integer,bigint,integer,bigint) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
