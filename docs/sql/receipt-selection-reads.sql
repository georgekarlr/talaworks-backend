begin;
-- Keep a single access path. Form and conversation reads need permission
-- to view the receipt, but previously built and discarded its entire JSON.
-- Preserve the existing RPCs, owners, independent role checks and all writes.
-- Run atomically after testing against the pinned definitions.
set local lock_timeout='2s';
set local statement_timeout='12s';
do $guard$
begin
 if exists (
   select from (values
     ('tw_identity.data_staff_detail(uuid,uuid,uuid)','5ad42a0878a9c1294bfe8cdd1fc224d2'),
     ('tw_identity.flow_command_v1(jsonb)','82b905f170c77b3d5408fdd260475424'),
     ('tw_identity.case_activity_v1(jsonb)','8dd0ec64a111524d4d07a8f69c5f66e1')
   ) expected(sig,fingerprint)
   left join pg_catalog.pg_proc p on p.oid=to_regprocedure(expected.sig)
   where md5(pg_catalog.pg_get_functiondef(p.oid)) is distinct from expected.fingerprint
      or pg_get_userbyid(p.proowner)<>'postgres'
 ) then raise exception 'Receipt definitions changed. Review before applying.';end if;
end $guard$;

-- The helper runs only inside the existing protected functions. It neither
-- accepts an actor nor grants a new entry point to application roles.
CREATE FUNCTION tw_identity.staff_receipt_projection_v1(p_org uuid, p_group uuid, p_id uuid, p_full boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY INVOKER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); v_role text; stage_level integer; r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; st jsonb; allowed text[]:='{}'; g tw_identity.groups%rowtype;
begin
 perform tw_identity.require_data_processing();
 v_role:=tw_identity.data_staff_role(p_org,p_group,a);
 if v_role is null or v_role not in ('Owner','Manager','Processor','Approver','Viewer') then raise exception 'Access denied' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where org_id=p_org and group_id=p_group and id=p_id and status='submitted';
 -- This stable function sees one row and one snapshot. Read its stage
 -- grant once for visibility and the action list, and deny an absent row.
 if found then stage_level:=tw_identity.stage_access_v1(r,a);end if;
 if coalesce(stage_level,0)=0 then raise exception 'Access denied' using errcode='42501';end if;
 select metadata_fields into strict v.metadata_fields from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group and version=r.rule_version;
 select name,status into strict g.name,g.status from tw_identity.groups where org_id=p_org and id=p_group;
 -- All session, processing, grant, scope, stage and record checks are
 -- above this boundary. Only the detail response needs the presentation.
 if p_full is false then return null;end if;
 st:=tw_identity.data_case_state(p_id);
 if stage_level=2 and g.status<>'archived' and r.applicant_id<>a then
  if st->>'state'='received' and v_role in ('Owner','Manager','Processor','Approver') then allowed:=array['start_review'];
  elsif st->>'state'='in_review' and v_role in ('Owner','Manager','Approver') then allowed:=array['approve','reject'];
  elsif st->>'state' in ('approved','rejected') and v_role in ('Owner','Manager','Approver') then allowed:=array['close'];end if;
 end if;
 if 'approve'=any(allowed) and exists(select 1 from tw_identity.stage_outputs_v1(r) x where x.org_id=r.org_id and x.group_id=r.group_id and x.rule_version=r.rule_version and x.policy<>'status_only') and not exists(select 1 from tw_identity.approval_output_releases x where x.submission_id=r.id) then allowed:=array_remove(allowed,'approve');end if;
 if r.interactive_state is not null and cardinality(allowed)>0 then
   allowed:=array(select command from unnest(allowed) command where tw_identity.decision_permitted_v1(r,a,command));
  end if;
  return jsonb_build_object('submission',tw_identity.data_submission_projection(r),'groupName',g.name,'metadataFields',v.metadata_fields,'applicant',tw_identity.applicant_label_v1(r.id),'workflow',tw_identity.authored_workflow_v1(r.id,st),'allowedCommands',case when 'approve'=any(allowed) and tw_identity.appointment_pending_v1(r) then to_jsonb(allowed)-'approve' else to_jsonb(allowed) end);
end $function$;
REVOKE ALL ON FUNCTION tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)
 FROM public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION tw_identity.data_staff_detail(p_org uuid, p_group uuid, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 return tw_identity.staff_receipt_projection_v1(p_org,p_group,p_id,true);
end $function$;

-- Replace only the discarded read. Even a missing command takes the original
-- path. Preserve the subsequent fresh role lookup in both volatile functions.
do $readers$
declare
 signature regprocedure;
 source text;
 previous constant text:=$previous$perform tw_identity.data_staff_detail(o,g,sid);$previous$;
 replacement constant text:=$replacement$if cmd='read' then
   perform tw_identity.staff_receipt_projection_v1(o,g,sid,false);
  else
   perform tw_identity.data_staff_detail(o,g,sid);
  end if;$replacement$;
begin
 foreach signature in array array['tw_identity.flow_command_v1(jsonb)'::regprocedure,
                                   'tw_identity.case_activity_v1(jsonb)'::regprocedure] loop
  source:=pg_catalog.pg_get_functiondef(signature);
  if array_length(string_to_array(source,previous),1) is distinct from 2 then
   raise exception 'Unexpected number of receipt checks';
  end if;
  execute replace(source,previous,replacement);
 end loop;
end $readers$;

do $verify$
declare helper regprocedure:='tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)'::regprocedure;
begin
 if exists(select from pg_proc where oid=helper and (prosecdef or pg_get_userbyid(proowner)<>'postgres'))
    or exists(select from unnest(array['authenticated','anon','service_role']) r
              where has_function_privilege(r,helper,'execute')) then
   raise exception 'The private receipt helper must not be callable by the API';
 end if;
end $verify$;
commit;
