-- Inactive extended admission readiness. No activation, provider access,
-- grants, or automatic group migration. Preserve legacy scalar guards.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_admissions,tw_identity.workflow_versions,tw_identity.workflow_route_acceptances IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_admission_configuration_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_completion_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 THEN RAISE EXCEPTION 'Inactive extended admission prerequisites required';END IF;
END $guard$;
ALTER TABLE tw_identity.data_intake_gate
 ADD COLUMN workflow_extended_admission_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_extended_admission_review_only_v1 CHECK(NOT workflow_extended_admission_enabled);
-- Evaluate only a sealed canonical version. For initial configuration
-- inspect direct outbound dependencies, which must already be admitted.
-- At actual entry recheck destination-local readiness, not recursive
-- downstream availability. The chosen route separately rechecks acceptance.
CREATE FUNCTION tw_identity.workflow_version_readiness_v1(w tw_identity.workflow_versions,p_routes boolean)
RETURNS text[] LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE reasons text[]:='{}';attachments boolean;d tw_identity.attachment_destinations%rowtype;fp text;r tw_identity.workflow_routes%rowtype;t tw_identity.workflow_versions%rowtype;
BEGIN
 IF w.org_id IS NULL OR w.group_id IS NULL OR w.version IS NULL OR w.sealed_at IS NULL OR p_routes IS NULL THEN RETURN ARRAY['version-unavailable'];END IF;
 attachments:=EXISTS(SELECT 1 FROM tw_identity.workflow_forms f CROSS JOIN LATERAL jsonb_array_elements(f.definition->'fields') x WHERE (f.org_id,f.group_id,f.version)=(w.org_id,w.group_id,w.version) AND x.value->>'type'='attachment');
 IF (w.advanced_conditions IS NOT NULL OR attachments OR w.attachment_destination_id IS NOT NULL OR (p_routes AND EXISTS(SELECT 1 FROM tw_identity.workflow_routes WHERE (org_id,group_id,version)=(w.org_id,w.group_id,w.version) AND kind='next_group')))
 AND NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_extended_admission_enabled)
 THEN reasons:=array_append(reasons,'extended-admission-review');END IF;
 IF w.guidance_definition IS NOT NULL AND NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_guidance_enabled) THEN reasons:=array_append(reasons,'guidance-unavailable');END IF;
 IF w.advanced_conditions IS NOT NULL THEN
  IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_advanced_publication_enabled AND workflow_advanced_routes_enabled) THEN reasons:=array_append(reasons,'advanced-admission-review');END IF;
  -- Revalidate exact sealed form/template/route coverage.
  PERFORM tw_identity.workflow_validate_advanced_publication(w.org_id,w.group_id,w.version,w.advanced_conditions);
 END IF;
 IF attachments OR w.attachment_destination_id IS NOT NULL THEN
  IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_binding_enabled AND workflow_attachment_ownership_enabled AND workflow_attachment_reservations_enabled AND workflow_attachment_transfers_enabled AND workflow_attachment_completion_enabled AND workflow_attachment_reads_enabled AND workflow_attachment_cancellation_enabled AND workflow_attachment_multipart_enabled AND workflow_attachment_retirement_enabled AND workflow_attachment_recovery_enabled AND workflow_attachment_removal_enabled)
  THEN reasons:=array_append(reasons,'attachment-admission-review');END IF;
  IF NOT attachments OR w.attachment_destination_id IS NULL THEN reasons:=array_append(reasons,'attachment-binding-missing');
  ELSE
   SELECT * INTO d FROM tw_identity.attachment_destinations WHERE (org_id,group_id,id)=(w.org_id,w.group_id,w.attachment_destination_id) AND enabled AND verified_at IS NOT NULL;
   IF NOT FOUND THEN reasons:=array_append(reasons,'attachment-destination-unavailable');
   ELSE
    IF d.mode='talaworks_managed' THEN SELECT fingerprint INTO fp FROM tw_identity.managed_destination_bindings WHERE destination_id=d.id;
    ELSIF d.mode='byos' THEN SELECT fingerprint INTO fp FROM tw_identity.byos_destination_bindings WHERE destination_id=d.id;
    END IF;
    IF fp IS NULL OR NOT coalesce(tw_identity.runtime_destination_registered(d.id),false) OR NOT coalesce(tw_identity.physical_binding_matches(d.id,d.mode,fp),false)
    THEN reasons:=array_append(reasons,'attachment-destination-unavailable');END IF;
   END IF;
  END IF;
 END IF;
 IF p_routes THEN
  FOR r IN SELECT * FROM tw_identity.workflow_routes WHERE (org_id,group_id,version)=(w.org_id,w.group_id,w.version) AND kind='next_group' ORDER BY id LOOP
   IF NOT tw_identity.workflow_route_is_accepted(w.org_id,w.group_id,w.version,r.step_id,r.id)
   THEN reasons:=array_append(reasons,'cross-group-owner-acceptance-missing');END IF;
   SELECT y.* INTO t FROM tw_identity.workflow_admissions a JOIN tw_identity.workflow_versions y USING(org_id,group_id,version)
    JOIN tw_identity.groups g ON (g.org_id,g.id)=(a.org_id,a.group_id)
    WHERE (a.org_id,a.group_id,a.version)=(w.org_id,r.target_group_id,r.target_version) AND y.sealed_at IS NOT NULL AND g.status IN ('paused','active');
   IF NOT FOUND THEN reasons:=array_append(reasons,'cross-group-admission-missing');
   ELSIF cardinality(tw_identity.workflow_version_readiness_v1(t,false))<>0
    OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_steps s WHERE (s.org_id,s.group_id,s.version,s.id)=(w.org_id,r.target_group_id,r.target_version,r.target_step_id) AND s.position=1)
    OR NOT EXISTS(SELECT 1 FROM tw_identity.group_intake_settings WHERE org_id=w.org_id AND group_id=r.target_group_id)
    OR EXISTS(SELECT 1 FROM tw_identity.intake_rule_versions WHERE org_id=w.org_id AND group_id=r.target_group_id)
    OR EXISTS(SELECT 1 FROM tw_identity.data_submissions WHERE org_id=w.org_id AND group_id=r.target_group_id)
   THEN reasons:=array_append(reasons,'cross-group-destination-unavailable');END IF;
  END LOOP;
 END IF;
 RETURN ARRAY(SELECT DISTINCT x FROM unnest(reasons) x ORDER BY x);
END $f$;
REVOKE ALL ON FUNCTION tw_identity.workflow_version_readiness_v1(tw_identity.workflow_versions,boolean) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_service,tw_attachment_cleanup;
CREATE OR REPLACE FUNCTION tw_identity.workflow_owner_admission_v1(q jsonb,p_configure boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a uuid:=tw_identity.actor();g tw_identity.groups%rowtype;w tw_identity.workflow_versions%rowtype;
 org uuid;gid uuid;ver integer;rev integer;existing integer;reasons text[]:='{}';configured boolean;
BEGIN
 IF p_configure IS NULL OR tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR a IS DISTINCT FROM auth.uid()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_admission_configuration_enabled)
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,CASE WHEN p_configure THEN ARRAY['organizationId','groupId','version','groupRevision','confirm'] ELSE ARRAY['organizationId','groupId','version','groupRevision'] END),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'organizationId'),false) OR NOT coalesce(tw_identity.workflow_uuid(q->'groupId'),false)
 OR NOT coalesce(tw_identity.workflow_integer(q->'version',1,2147483647),false)
 OR NOT coalesce(tw_identity.workflow_integer(q->'groupRevision',1,2147483646),false)
 OR (p_configure AND q->'confirm' IS DISTINCT FROM 'true'::jsonb)
 THEN RAISE EXCEPTION 'Admission configuration unavailable' USING errcode='42501';END IF;
 org:=(q->>'organizationId')::uuid;gid:=(q->>'groupId')::uuid;ver:=(q->>'version')::integer;rev:=(q->>'groupRevision')::integer;
 PERFORM tw_identity.storage_lock_budget_v2();
 PERFORM tw_identity.group_directory_lock(org,a);
 SELECT * INTO STRICT g FROM tw_identity.groups WHERE org_id=org AND id=gid FOR UPDATE;
 IF g.owner_id IS DISTINCT FROM a OR tw_identity.data_staff_role(org,gid,a) IS DISTINCT FROM 'Owner'
 THEN RAISE EXCEPTION 'Owner required' USING errcode='42501';END IF;
 SELECT * INTO STRICT w FROM tw_identity.workflow_versions WHERE org_id=org AND group_id=gid AND version=ver AND sealed_at IS NOT NULL;
 SELECT version INTO existing FROM tw_identity.workflow_admissions WHERE org_id=org AND group_id=gid FOR UPDATE;
 configured:=coalesce(existing=ver,false);
 IF g.status<>'paused' THEN reasons:=array_append(reasons,'group-not-paused');END IF;
 IF g.revision<>rev THEN reasons:=array_append(reasons,'revision-conflict');END IF;
 IF existing IS NOT NULL AND existing<>ver THEN reasons:=array_append(reasons,'version-already-selected');END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.intake_rule_versions WHERE org_id=org AND group_id=gid) OR EXISTS(SELECT 1 FROM tw_identity.data_submissions WHERE org_id=org AND group_id=gid)
 THEN reasons:=array_append(reasons,'legacy-intake-present');END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.group_intake_settings WHERE org_id=org AND group_id=gid) THEN reasons:=array_append(reasons,'eligibility-not-configured');END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_visits WHERE org_id=org AND group_id=gid) AND NOT configured THEN reasons:=array_append(reasons,'existing-workflow-history');END IF;
 reasons:=reasons||tw_identity.workflow_version_readiness_v1(w,true);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.workflow_steps WHERE org_id=org AND group_id=gid AND version=ver AND position=1) THEN reasons:=array_append(reasons,'missing-entry-step');END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_instances_enabled AND workflow_publication_enabled AND workflow_transitions_enabled) THEN reasons:=array_append(reasons,'lifecycle-unavailable');END IF;
 IF p_configure THEN
  IF cardinality(reasons)<>0 THEN RAISE EXCEPTION 'Admission readiness failed' USING errcode='40001';END IF;
  IF NOT configured THEN
   INSERT INTO tw_identity.workflow_admissions(org_id,group_id,version) VALUES(org,gid,ver);
   UPDATE tw_identity.groups SET revision=revision+1 WHERE org_id=org AND id=gid RETURNING * INTO g;
   INSERT INTO tw_identity.audit(actor_id,org_id,event,target_id,group_revision) VALUES(a,org,'workflow_admission_configured',gid,g.revision);
   configured:=true;
  END IF;
 END IF;
 RETURN jsonb_build_object('organizationId',org,'groupId',gid,'version',ver,'groupRevision',g.revision,'configured',configured,'ready',cardinality(reasons)=0,'blockers',to_jsonb(reasons));
END $f$;

create or replace function tw_identity.workflow_guard_advanced_admission() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from tw_identity.workflow_versions w where (w.org_id,w.group_id,w.version)=(new.org_id,new.group_id,new.version)
 AND (w.advanced_conditions IS NOT NULL OR w.attachment_destination_id IS NOT NULL OR EXISTS(SELECT 1 FROM tw_identity.workflow_forms f CROSS JOIN LATERAL jsonb_array_elements(f.definition->'fields') x WHERE (f.org_id,f.group_id,f.version)=(w.org_id,w.group_id,w.version) AND x.value->>'type'='attachment')))
 then
  if NOT EXISTS(SELECT 1 FROM tw_identity.workflow_versions w WHERE (w.org_id,w.group_id,w.version)=(new.org_id,new.group_id,new.version) AND w.sealed_at IS NOT NULL AND cardinality(tw_identity.workflow_version_readiness_v1(w,true))=0)
  then raise exception 'Extended workflow admission unavailable' using errcode='42501';end if;
 end if;
 return new;
end $$;

create or replace function tw_identity.workflow_guard_visit_version() returns trigger language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;
begin
 select * into w from tw_identity.workflow_versions where org_id=new.org_id and group_id=new.group_id and version=new.version and sealed_at is not null;
 if not found then raise exception 'Unsealed workflow version' using errcode='42501';end if;
 if w.advanced_conditions IS NOT NULL OR w.attachment_destination_id IS NOT NULL OR EXISTS(SELECT 1 FROM tw_identity.workflow_forms f CROSS JOIN LATERAL jsonb_array_elements(f.definition->'fields') x WHERE (f.org_id,f.group_id,f.version)=(w.org_id,w.group_id,w.version) AND x.value->>'type'='attachment') THEN
  if cardinality(tw_identity.workflow_version_readiness_v1(w,false))<>0
  OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_admissions a WHERE (a.org_id,a.group_id,a.version)=(new.org_id,new.group_id,new.version))
  then raise exception 'Extended workflow visit unavailable' using errcode='42501';end if;
 end if;
 if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 return new;
end $$;


create or replace function tw_identity.workflow_route_operational(v tw_identity.workflow_visits,s tw_identity.workflow_step_instances,r tw_identity.workflow_routes,p_applicant uuid,p_role text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if (r.org_id,r.group_id,r.version,r.step_id) is distinct from (v.org_id,v.group_id,v.version,s.step_id)
 or p_role is null or p_role not in ('Owner','Manager','Processor','Approver')
 or (r.kind<>'next_step' and p_role not in ('Owner','Manager','Approver')) then return false;end if;
 if tw_identity.workflow_route_matches(v,s,r.id) is distinct from true then return false;end if;
 if r.kind='next_group' then
  return v.visit_number<2147483647
   and tw_identity.workflow_route_is_accepted(v.org_id,v.group_id,v.version,s.step_id,r.id)
   and tw_identity.workflow_destination_eligible(v.org_id,r.target_group_id,p_applicant)
   and exists(select 1 from tw_identity.workflow_admissions x join tw_identity.workflow_versions y using(org_id,group_id,version) where x.org_id=v.org_id and x.group_id=r.target_group_id and x.version=r.target_version and y.sealed_at is not null AND cardinality(tw_identity.workflow_version_readiness_v1(y,false))=0)
   and not exists(select 1 from tw_identity.intake_rule_versions where org_id=v.org_id and group_id=r.target_group_id)
   and not exists(select 1 from tw_identity.workflow_visits q join tw_identity.workflow_applications z on z.id=q.application_id where q.org_id=v.org_id and q.group_id=r.target_group_id and z.applicant_id=p_applicant);
 elsif r.kind='next_step' then
  return s.sequence<2147483647 and exists(select 1 from tw_identity.workflow_steps x join tw_identity.workflow_steps y using(org_id,group_id,version) where x.org_id=v.org_id and x.group_id=v.group_id and x.version=v.version and x.id=r.target_step_id and y.id=s.step_id and x.position>y.position);
 end if;
 return r.kind in ('approve','reject');
end $$;


COMMIT;
