-- Source-only upgrade, separate from settlement and billing operations.
-- Prerequisite: the complete, compatible organization quota baseline is
-- installed and the existing C2 owner/session and organization RPC reviewed.
-- This file is not executed by application startup or deployment.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $preflight$
BEGIN
 IF to_regprocedure('tw_identity.org_detail(uuid)') IS NULL
 OR to_regprocedure('tw_identity.organization_database_capacity_v1(uuid)') IS NULL
 OR to_regclass('tw_identity.organization_database_quota_v1') IS NULL THEN
  RAISE EXCEPTION 'Organization capacity prerequisites unavailable';
 END IF;
END $preflight$;
-- Preserve existing C2 permissions, public RPC and grants. The private
-- capacity projection independently rechecks the verified active owner.
CREATE OR REPLACE FUNCTION tw_identity.org_detail(p_org uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE a uuid:=tw_identity.actor(); o jsonb; owns boolean; creates boolean; result jsonb;
BEGIN
 o:=tw_identity.org_projection(p_org,a);
 owns:=(o->>'ownerPrincipalId')=a::text;
 SELECT can_create_groups INTO creates FROM tw_identity.memberships WHERE org_id=p_org AND principal_id=a;
 result:=jsonb_build_object('organization',o,'permissions',jsonb_build_object('isActiveOwner',owns,'canManageOrgSettings',owns,'canManageDirectory',owns,'canCreateGroups',owns OR creates,'canManageRetentionFloor',owns));
 IF owns AND o->>'status'='active' AND EXISTS(
  SELECT 1 FROM tw_identity.memberships m WHERE m.org_id=p_org AND m.principal_id=a AND m.status='active'
 ) AND EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 q WHERE q.org_id=p_org) THEN
  result:=result||jsonb_build_object('databaseCapacity',tw_identity.organization_database_capacity_v1(p_org));
 END IF;
 RETURN result;
END $function$;
COMMIT;
