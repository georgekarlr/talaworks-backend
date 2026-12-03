-- Private staff page. Keep command and cleanup entry points ungranted.
-- Same snapshot as the complete staff readiness calculation.
begin;
create function tw_identity.staff_output_page(p_submission uuid,p_case_revision integer,p_draft_revision integer,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();s tw_identity.data_submissions%rowtype;v tw_identity.approval_output_rule_versions%rowtype;d tw_identity.approval_output_drafts%rowtype;
 summary jsonb; result jsonb;role_name text;can_manage boolean;cleanup boolean;editable boolean;commands text[]:='{}';
begin
 if p_case_revision is null or p_case_revision<1 or (p_draft_revision is not null and p_draft_revision<1) or p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Invalid page request' using errcode='22023';end if;
 summary:=tw_identity.staff_output_readiness(p_submission);
 if (summary->>'caseRevision')::integer is distinct from p_case_revision or (summary->>'revision')::integer is distinct from p_draft_revision then raise exception 'Output revision changed' using errcode='40001';end if;
 if summary->>'policy'='status_only' then
  return jsonb_build_object('summary',summary,'slots','[]'::jsonb,'items','[]'::jsonb,'allowedCommands','[]'::jsonb,'nextCursor',null);
 end if;
 select * into strict s from tw_identity.data_submissions where id=p_submission and status='submitted';
 select * into strict v from tw_identity.approval_output_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=s.rule_version;
 select * into d from tw_identity.approval_output_drafts where submission_id=s.id;
 role_name:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
 cleanup:=exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled);
 can_manage:=coalesce(not (summary->>'released')::boolean and d.id is not null and (role_name in ('Owner','Manager') or d.author_id=a),false);
 editable:=coalesce(not (summary->>'released')::boolean and tw_identity.configured_destination_accepts_new_files(v.destination_id)
  and exists(select 1 from tw_identity.groups g where g.id=s.group_id and g.org_id=s.org_id and g.status<>'archived')
  and exists(select 1 from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state='in_review'),false);
 if d.id is null then
  if editable then commands:=array['create'];end if;
 else
  if editable and d.author_id=a and d.case_revision=s.revision then commands:=array_append(commands,'reserve');end if;
  if editable and role_name in ('Owner','Manager') and (summary->>'activeCount')::bigint=0 then commands:=array_append(commands,'take_over');end if;
  if (summary->>'canReviewRelease')::boolean then commands:=array_append(commands,'approve_release');end if;
 end if;
 with lookahead as materialized (
  select r.id,r.slot_id,r.expected_bytes,r.expected_mime,r.cleanup_key,r.committed_at,r.attempt_id,r.expires_at
  from tw_identity.approval_output_reservations r where r.draft_id=d.id and r.released_at is null and (p_after is null or r.id>p_after)
  order by r.id limit p_limit+1
 ), visible as (select * from lookahead order by id limit p_limit)
 select jsonb_build_object('summary',summary,'slots',v.slots,'allowedCommands',to_jsonb(commands),
  'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',r.id,'slotId',r.slot_id,'bytes',r.expected_bytes,'mime',r.expected_mime,
   'status',case when r.cleanup_key is not null then 'removal_pending' when r.committed_at is not null then 'committed' when r.attempt_id is not null then 'unconfirmed' when r.expires_at<=now() then 'expired' else 'reserved' end,
   'canRemove',can_manage and cleanup and r.cleanup_key is null) order by r.id) from visible r),'[]'::jsonb),
  'nextCursor',case when (select count(*) from lookahead)>p_limit then (select id from visible order by id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function tw_identity.staff_output_page(uuid,integer,integer,uuid,integer) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
