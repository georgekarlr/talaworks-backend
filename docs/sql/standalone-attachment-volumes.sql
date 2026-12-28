-- Register the optional Node provider without activating it. No grants or row changes.
-- Existing B2 registrations still require the central bucket and organization pin.
SET LOCAL lock_timeout='3s';
DO $guard$
BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='tw_identity.physical_binding_matches(uuid,text,text)'::regprocedure)
     IS DISTINCT FROM 'e730178b940ea9f832b19459b33a6eba'
    OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='tw_attachment_http_private.check_central_binding_v1()'::regprocedure)
        IS DISTINCT FROM 'b6f2e93440c409c9b7145419c336daaf'
    OR NOT EXISTS (SELECT FROM pg_trigger WHERE tgrelid='tw_identity.managed_destination_bindings'::regclass
                  AND tgname='check_central_binding_v1' AND tgenabled='O')
    OR NOT EXISTS (SELECT FROM pg_trigger WHERE tgrelid='tw_identity.managed_destination_bindings'::regclass
                  AND tgname='managed_binding_immutable' AND tgenabled='O')
 THEN RAISE EXCEPTION 'Unexpected storage contract'; END IF;
END $guard$;
ALTER TABLE tw_identity.managed_destination_bindings
 DROP CONSTRAINT managed_destination_bindings_provider_check,
 ADD CONSTRAINT managed_destination_bindings_provider_check CHECK(provider IN ('b2_native_v4','posix_volume_v1'));
CREATE OR REPLACE FUNCTION tw_identity.physical_binding_matches(p_id uuid,p_mode text,p_fingerprint text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM tw_identity.attachment_destinations d WHERE d.id=p_id AND d.mode=p_mode AND
 ((p_mode='byos' AND EXISTS(SELECT 1 FROM tw_identity.byos_destination_bindings b WHERE b.destination_id=d.id
   AND b.provider='b2_native_v4' AND b.fingerprint=p_fingerprint))
 OR (p_mode='talaworks_managed' AND EXISTS(SELECT 1 FROM tw_identity.managed_destination_bindings b WHERE b.destination_id=d.id
   AND (b.provider='b2_native_v4' OR (b.provider='posix_volume_v1' AND session_user='tw_attachment_api_login'))
   AND b.fingerprint=p_fingerprint))))
$$;
CREATE OR REPLACE FUNCTION tw_attachment_http_private.check_central_binding_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $guard$
DECLARE expected text; volume uuid;
BEGIN
 IF NEW.provider='posix_volume_v1' THEN
  -- Provisioning is an explicit, privileged transaction for an unused destination.
  IF session_user<>'postgres' OR current_user<>'postgres'
     OR NOT EXISTS(SELECT FROM pg_roles WHERE rolname='tw_attachment_api_login' AND rolcanlogin)
  THEN RAISE EXCEPTION 'Standalone storage unavailable' USING errcode='42501'; END IF;
  volume:=nullif(current_setting('tw.provision_volume_id',true),'')::uuid;
  SELECT encode(sha256(convert_to('["posix-volume-v1","'||d.id::text||'","'||volume::text||'"]','UTF8')),'hex')
   INTO expected FROM tw_identity.attachment_destinations d
   WHERE d.id=NEW.destination_id AND d.mode='talaworks_managed' AND NOT d.enabled
   AND d.verified_at IS NULL FOR UPDATE OF d;
  IF expected IS NULL OR NEW.fingerprint IS DISTINCT FROM expected
  THEN RAISE EXCEPTION 'Invalid standalone binding' USING errcode='42501'; END IF;
  RETURN NEW;
 END IF;
 SELECT encode(sha256(convert_to(
   '["b2-native-v4-managed","'||d.id::text||'","'||b.account_id||'","'||b.bucket_id||
   '","org-'||d.org_id::text||'/'||d.id::text||'/"]','UTF8')),'hex')
 INTO expected
 FROM tw_identity.attachment_destinations d
 CROSS JOIN tw_attachment_http_private.managed_bucket_v1 b
 WHERE d.id=NEW.destination_id AND d.mode='talaworks_managed' AND NOT d.enabled
 AND d.verified_at IS NULL AND b.singleton FOR UPDATE OF d;
 IF expected IS NULL OR NEW.provider IS DISTINCT FROM 'b2_native_v4'
 OR NEW.fingerprint IS DISTINCT FROM expected THEN
  RAISE EXCEPTION 'Managed bucket or organization scope mismatch' USING errcode='42501';
 END IF;
 RETURN NEW;
END $guard$;
