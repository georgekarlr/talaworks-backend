-- Initial setup only. Register the non-secret B2 identifiers separately as postgres.
-- No keys, user grants, storage assignments or activation flags are installed here.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
LOCK TABLE tw_identity.attachment_destinations, tw_identity.managed_destination_bindings
 IN SHARE ROW EXCLUSIVE MODE;
DO $check$
BEGIN
 IF EXISTS (SELECT FROM tw_identity.managed_destination_bindings)
 OR EXISTS (SELECT FROM tw_identity.attachment_destinations WHERE mode='talaworks_managed')
 THEN RAISE EXCEPTION 'Reconcile existing managed destinations before initial setup'; END IF;
END $check$;

CREATE TABLE tw_attachment_http_private.managed_bucket_v1 (
 singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
 account_id text NOT NULL CHECK (account_id ~ '^[a-zA-Z0-9._-]{1,128}$'),
 bucket_id text NOT NULL CHECK (bucket_id ~ '^[a-zA-Z0-9._-]{1,128}$'),
 bucket_name text NOT NULL CHECK (bucket_name ~ '^[a-zA-Z0-9-]{6,50}$')
);
ALTER TABLE tw_attachment_http_private.managed_bucket_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_attachment_http_private.managed_bucket_v1 FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION tw_attachment_http_private.protect_managed_bucket_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $guard$
BEGIN
 RAISE EXCEPTION 'Changing the managed bucket requires a migration' USING errcode='42501';
END $guard$;
CREATE TRIGGER protect_managed_bucket_v1 BEFORE UPDATE OR DELETE OR TRUNCATE
 ON tw_attachment_http_private.managed_bucket_v1 FOR EACH STATEMENT
 EXECUTE FUNCTION tw_attachment_http_private.protect_managed_bucket_v1();

-- Independently reproduce destinationFingerprint using the owning organization of
-- the destination. Both the original staging function and direct inserts pass here.
CREATE FUNCTION tw_attachment_http_private.check_central_binding_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $guard$
DECLARE expected text;
BEGIN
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
CREATE TRIGGER check_central_binding_v1 BEFORE INSERT ON tw_identity.managed_destination_bindings
 FOR EACH ROW EXECUTE FUNCTION tw_attachment_http_private.check_central_binding_v1();

-- The existing routine still owns membership of the group, quotas, transaction
-- locks, service gates and allocation. Operators supply no per-group bucket IDs.
CREATE FUNCTION tw_attachment_http_private.stage_central_group_v1(
 p_org uuid,p_group uuid,p_destination uuid,p_quota_bytes bigint,p_attempts integer,
 p_held_bytes bigint,p_global_attempts integer,p_global_bytes bigint)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $stage$
DECLARE bucket tw_attachment_http_private.managed_bucket_v1%ROWTYPE;
BEGIN
 SELECT * INTO STRICT bucket FROM tw_attachment_http_private.managed_bucket_v1 WHERE singleton;
 PERFORM tw_identity.stage_managed_group_v1(p_org,p_group,p_destination,bucket.account_id,
  bucket.bucket_id,p_quota_bytes,p_attempts,p_held_bytes,p_global_attempts,p_global_bytes);
END $stage$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.protect_managed_bucket_v1(),
 tw_attachment_http_private.check_central_binding_v1(),
 tw_attachment_http_private.stage_central_group_v1(uuid,uuid,uuid,bigint,integer,bigint,integer,bigint)
 FROM PUBLIC,anon,authenticated,service_role;

DO $acl$
BEGIN
 IF EXISTS (SELECT FROM pg_catalog.pg_class c,
  LATERAL pg_catalog.aclexplode(coalesce(c.relacl,pg_catalog.acldefault('r',c.relowner))) a
  WHERE c.oid='tw_attachment_http_private.managed_bucket_v1'::regclass AND a.grantee<>c.relowner)
 OR EXISTS (SELECT FROM pg_catalog.pg_proc p,
  LATERAL pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
  WHERE p.pronamespace='tw_attachment_http_private'::regnamespace
  AND p.proname IN ('protect_managed_bucket_v1','check_central_binding_v1','stage_central_group_v1')
  AND a.grantee<>p.proowner)
 THEN RAISE EXCEPTION 'Central storage setup must be private'; END IF;
END $acl$;
