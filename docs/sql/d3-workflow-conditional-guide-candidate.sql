-- Private conditional preparation guide. No admission or grant changes.
begin;
-- Only from a canonical sealed version. The scoped guide command must first
-- authorize applicant eligibility and exact active admission under locks.
-- This payload contains published configuration only: no application rows,
-- answers, staff assignments, provider coordinates or verified file access.
create function tw_identity.workflow_conditional_guide(w tw_identity.workflow_versions) returns jsonb
language plpgsql security definer set search_path='' as $$
declare canonical tw_identity.workflow_versions%rowtype;
begin
 select * into canonical from tw_identity.workflow_versions v where (v.org_id,v.group_id,v.version)=(w.org_id,w.group_id,w.version) and v.sealed_at is not null;
 if not found or canonical.advanced_conditions is null then raise exception 'Conditional guide unavailable' using errcode='42501';end if;
 -- Reload from the database rather than treating the caller's composite
 -- definition as authoritative. Reuse exact publication validators.
 if canonical.guidance_definition is not null then
  perform tw_identity.workflow_validate_guidance(canonical.org_id,canonical.group_id,canonical.version,canonical.guidance_definition);
 end if;
 perform tw_identity.workflow_validate_advanced_publication(canonical.org_id,canonical.group_id,canonical.version,canonical.advanced_conditions);
 return jsonb_build_object('kind','conditional','organizationId',canonical.org_id,'groupId',canonical.group_id,'version',canonical.version,
 'definition',canonical.publication_definition,'guidance',canonical.guidance_definition,'conditions',canonical.advanced_conditions);
end $$;

create or replace function tw_identity.workflow_group_guide(p_org uuid,p_group uuid,p_version integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;steps jsonb;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform tw_identity.workflow_require_guidance();
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Guide unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found or not coalesce(tw_identity.native_applicant_eligible(p_org,p_group),false) then raise exception 'Guide unavailable' using errcode='42501';end if;
 select y.* into w from tw_identity.workflow_admissions x join tw_identity.workflow_versions y using(org_id,group_id,version)
 where x.org_id=p_org and x.group_id=p_group and x.version=p_version and y.sealed_at is not null;
 if not found or exists(select 1 from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group) then raise exception 'Guide unavailable' using errcode='42501';end if;
 if w.advanced_conditions is not null then return tw_identity.workflow_conditional_guide(w);end if;
 select coalesce(jsonb_agg(jsonb_build_object('stepId',s.value->'id','title',s.value->'title',
 'instructions',coalesce(g.value->'instructions','""'::jsonb),'formInstructions',s.value->'primary'->'definition'->'instructions',
 'referenceIds','[]'::jsonb,'primaryRequirements',coalesce((select jsonb_agg(f.value order by f.n) from jsonb_array_elements(s.value->'primary'->'definition'->'fields') with ordinality f(value,n) where f.value->>'type'='attachment'),'[]'::jsonb),
 'additionalTemplates',coalesce((select jsonb_agg(jsonb_build_object('templateId',a.value->'id','title',a.value->'definition'->'title','when','if_requested','instructions',a.value->'definition'->'instructions','requirements',coalesce((select jsonb_agg(f.value order by f.n) from jsonb_array_elements(a.value->'definition'->'fields') with ordinality f(value,n) where f.value->>'type'='attachment'),'[]'::jsonb)) order by a.n) from jsonb_array_elements(s.value->'additional') with ordinality a(value,n)),'[]'::jsonb),
 'condition',coalesce(g.value->'condition','null'::jsonb),
 'conditionOptions',coalesce((select f.value->'options' from jsonb_array_elements(s.value->'primary'->'definition'->'fields') f where f.value->'id'=g.value->'condition'->'fieldId'),'[]'::jsonb),
 'routes',coalesce((select jsonb_agg(r.value||jsonb_build_object('directions',coalesce(rg.value->'directions','""'::jsonb),'allowDocuments',coalesce(rg.value->'allowDocuments','false'::jsonb)) order by r.n) from jsonb_array_elements(s.value->'routes') with ordinality r(value,n)
 left join lateral (select z.value from jsonb_array_elements(coalesce(g.value->'routes','[]'::jsonb)) z where z.value->'routeId'=r.value->'id') rg on true),'[]'::jsonb)) order by s.n),'[]'::jsonb)
 into steps from jsonb_array_elements(w.publication_definition->'steps') with ordinality s(value,n)
 left join lateral(select z.value from jsonb_array_elements(coalesce(w.guidance_definition->'steps','[]'::jsonb)) z where z.value->'stepId'=s.value->'id') g on true;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'version',p_version,'title',w.title,'overview',coalesce(w.guidance_definition->'overview','""'::jsonb),'referenceIds','[]'::jsonb,'steps',steps);
end $$;

revoke all on function tw_identity.workflow_conditional_guide(tw_identity.workflow_versions),tw_identity.workflow_group_guide(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
