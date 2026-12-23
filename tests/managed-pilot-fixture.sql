-- Minimal dependencies for an in-memory test only. The runner loads the
-- repository's staging, inventory, enrollment and activation functions.
CREATE SCHEMA tw_identity;
CREATE SCHEMA tw_billing_private;
CREATE SCHEMA tw_attachment_http_private;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE ROLE authenticator;
CREATE ROLE tw_attachment_http_transfer;
CREATE ROLE tw_attachment_http_cleanup;
CREATE TABLE tw_attachment_http_private.registry(enabled boolean);
CREATE TABLE tw_identity.storage_retained_capacity_v2(enabled boolean);
CREATE TABLE tw_identity.data_intake_gate(singleton boolean PRIMARY KEY, enabled boolean,
 processing_enabled boolean,attachment_planning_enabled boolean,attachment_transfers_enabled boolean);
INSERT INTO tw_identity.data_intake_gate VALUES(true,true,true,true,false);

CREATE TABLE tw_identity.organizations(id uuid PRIMARY KEY,owner_id uuid,status text);
CREATE TABLE tw_identity.memberships(org_id uuid,principal_id uuid,status text);
CREATE TABLE tw_identity.groups(id uuid PRIMARY KEY,org_id uuid,owner_id uuid,name text,status text,UNIQUE(org_id,id));
CREATE TABLE tw_identity.group_grants(org_id uuid,group_id uuid,principal_id uuid,preset text);
CREATE TABLE tw_identity.organization_database_quota_v1(org_id uuid PRIMARY KEY,additional_gb integer DEFAULT 0,
 used_bytes bigint DEFAULT 0,reserved_bytes bigint DEFAULT 0,enforcement_enabled boolean DEFAULT false,policy_mode text DEFAULT 'data_only');
CREATE TABLE tw_identity.storage_attempt_budget_v2(singleton boolean PRIMARY KEY,max_held_attempts integer,max_held_bytes bigint);
CREATE TABLE tw_identity.storage_destination_budget_v2(destination_id uuid PRIMARY KEY,max_held_attempts integer,max_held_bytes bigint);
CREATE TABLE tw_identity.managed_destination_bindings(destination_id uuid PRIMARY KEY,provider text,fingerprint text);
CREATE TABLE tw_identity.byos_destination_bindings(destination_id uuid PRIMARY KEY);
CREATE TABLE tw_identity.data_submissions(id uuid PRIMARY KEY,org_id uuid,group_id uuid,status text);
CREATE TABLE tw_identity.database_case_completion_v1(submission_id uuid,org_id uuid);
CREATE TABLE tw_identity.data_case_workflow(submission_id uuid,state text);
CREATE TABLE tw_identity.attachment_reservations(org_id uuid,group_id uuid,destination_id uuid,expected_bytes bigint,released_at timestamptz);
CREATE TABLE tw_identity.approval_output_drafts(id uuid PRIMARY KEY,submission_id uuid);
CREATE TABLE tw_identity.approval_output_reservations(draft_id uuid,destination_id uuid,expected_bytes bigint,released_at timestamptz);
CREATE TABLE tw_identity.storage_attempts_v2(submission_id uuid,destination_id uuid);

-- Test doubles for the actor, access check and current paid allowance.
CREATE TABLE fixture(actor uuid,org uuid,allowance bigint);
CREATE FUNCTION tw_identity.actor() RETURNS uuid LANGUAGE sql AS $$ SELECT actor FROM public.fixture $$;
CREATE FUNCTION tw_billing_private.access_v1(uuid,uuid) RETURNS text LANGUAGE sql AS $$ SELECT CASE WHEN allowance IS NULL THEN 'expired' ELSE 'active' END FROM public.fixture WHERE org=$1 $$;
CREATE FUNCTION tw_billing_private.annual_term_v1(uuid) RETURNS TABLE(file_bytes bigint)
 LANGUAGE sql AS $$ SELECT allowance FROM public.fixture WHERE org=$1 AND allowance IS NOT NULL $$;
CREATE FUNCTION tw_billing_private.paid_managed_bytes_v3(uuid,integer) RETURNS bigint
 LANGUAGE sql AS $$ SELECT allowance FROM public.fixture WHERE org=$1 AND $2=0 $$;

-- The storage projections and org_detail are loaded from repository SQL.
-- This stand-in supplies the ordinary organization and subscription envelope.
ALTER TABLE tw_identity.memberships ADD COLUMN can_create_groups boolean DEFAULT false;
CREATE FUNCTION tw_billing_private.storage_capacity_v1(uuid,timestamptz) RETURNS TABLE(extra_db integer)
 LANGUAGE sql AS $$ SELECT 0 FROM public.fixture WHERE org=$1 AND allowance IS NOT NULL $$;
CREATE FUNCTION tw_identity.org_projection(p_org uuid,p_actor uuid) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('organizationId',o.id,'displayName','Pilot workspace','status',o.status,
  'ownerPrincipalId',o.owner_id,'retentionFloor','{}'::jsonb,
  'memberships',jsonb_build_array(jsonb_build_object('organizationId',o.id,'principalId',p_actor,
   'membershipId',p_actor,'displayName','Pilot member','status',m.status,
   'orgGrants',jsonb_build_object('isOrgOwner',p_actor=o.owner_id,'manageOrgDirectory',p_actor=o.owner_id,
    'manageOrgSettings',p_actor=o.owner_id,'manageRetentionFloor',p_actor=o.owner_id,'createGroups',m.can_create_groups))),
  'subscription',jsonb_build_object('access',tw_billing_private.access_v1(p_org,p_actor),
   'fileBytes',coalesce(f.allowance,0),'databaseBytes',CASE WHEN f.allowance IS NULL THEN 0 ELSE 1000000000 END,
   'expiresAt',CASE WHEN f.allowance IS NULL THEN '2000-01-01T00:00:00Z' ELSE '2099-01-01T00:00:00Z' END,
   'staffSeats',1,'revision',1,'priority','[]'::jsonb,'staffOrder','[]'::jsonb))
 FROM tw_identity.organizations o JOIN public.fixture f ON f.org=o.id
 JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=p_actor
 WHERE o.id=p_org AND m.status='active'
$$;
