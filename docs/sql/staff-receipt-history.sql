begin;
-- Read staff history once. Leave authorization, commands, applicant
-- history and the public receipt contract unchanged.
set local lock_timeout='2s';
set local statement_timeout='12s';
do $guard$
begin
 if exists (
  select from (values
   ('tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)','c5aa785541ec3c42830768e52708026c'),
   ('tw_identity.data_case_public_history(uuid)','50edcfdee383880a44c34fba0cd602eb'),
   ('tw_identity.data_case_state(uuid)','fc72ee6e9d051167ecbdd0cfd92e6d8a'),
   ('tw_identity.authored_workflow_v1(uuid,jsonb)','fd0ccf95681823c023b0452b1eb62cfd'),
   ('tw_identity.receipt_author_v1(tw_identity.data_submissions,uuid,text,text)','618d5dfefa93bb6b8833899056cfab3b')
  ) expected(sig,fingerprint)
  left join pg_catalog.pg_proc p on p.oid=to_regprocedure(expected.sig)
  where pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid)) is distinct from expected.fingerprint
     or pg_get_userbyid(p.proowner)<>'postgres'
 ) then raise exception 'Receipt history definitions changed. Review the staff projection.';end if;
end $guard$;

CREATE OR REPLACE FUNCTION tw_identity.staff_receipt_projection_v1(p_org uuid, p_group uuid, p_id uuid, p_full boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); v_role text; stage_level integer; r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; st jsonb; ambiguous boolean; allowed text[]:='{}'; g tw_identity.groups%rowtype;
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
 -- The submission has already passed every receipt check above. Build
 -- the staff history in revision order directly from its events. The same
 -- author function still checks session, membership and stage visibility.
 -- Keep the original cardinality error if legacy author keys are ambiguous.
 select jsonb_build_object(
    'state',coalesce(w.state,'received'),'decision',w.decision,'closedAt',w.closed_at,
    'history',coalesce(h.entries,'[]'::jsonb)
  ) || case when outbox.release_id is not null and w.decision='approved' then
    jsonb_build_object('outputReceipt',jsonb_build_object(
      'releaseId',outbox.release_id,'documentCount',outbox.document_count,
      'acknowledgedAt',outbox.acknowledged_at))
    else '{}'::jsonb end, h.ambiguous
 into strict st,ambiguous
 from (
   select jsonb_agg(
     jsonb_build_object('state',e.state,'reason',e.reason,'createdAt',e.created_at)
     || jsonb_strip_nulls(jsonb_build_object('author',
        tw_identity.receipt_author_v1(r,e.actor_id,e.state,e.reason)))
     order by e.revision
   ) entries, count(*)<>count(distinct (e.state,e.created_at,e.reason)) ambiguous
   from tw_identity.data_case_events e where e.submission_id=r.id
 ) h
 left join tw_identity.data_case_workflow w on w.submission_id=r.id
 left join tw_identity.output_receipts outbox on outbox.submission_id=w.submission_id;
 if ambiguous then raise exception 'Ambiguous receipt history' using errcode='21000';end if;
 if stage_level=2 and g.status<>'archived' and r.applicant_id<>a then
  if st->>'state'='received' and v_role in ('Owner','Manager','Processor','Approver') then allowed:=array['start_review'];
  elsif st->>'state'='in_review' and v_role in ('Owner','Manager','Approver') then allowed:=array['approve','reject'];
  elsif st->>'state' in ('approved','rejected') and v_role in ('Owner','Manager','Approver') then allowed:=array['close'];end if;
 end if;
 if 'approve'=any(allowed) and exists(select 1 from tw_identity.stage_outputs_v1(r) x where x.org_id=r.org_id and x.group_id=r.group_id and x.rule_version=r.rule_version and x.policy<>'status_only') and not exists(select 1 from tw_identity.approval_output_releases x where x.submission_id=r.id) then allowed:=array_remove(allowed,'approve');end if;
 if r.interactive_state is not null and cardinality(allowed)>0 then
   allowed:=array(select command from unnest(allowed) command where tw_identity.decision_permitted_v1(r,a,command));
  end if;
  return jsonb_build_object('submission',tw_identity.data_submission_projection(r),'groupName',g.name,'metadataFields',v.metadata_fields,'applicant',tw_identity.applicant_label_v1(r.id),'workflow',st,'allowedCommands',case when 'approve'=any(allowed) and tw_identity.appointment_pending_v1(r) then to_jsonb(allowed)-'approve' else to_jsonb(allowed) end);
end $function$;
commit;
