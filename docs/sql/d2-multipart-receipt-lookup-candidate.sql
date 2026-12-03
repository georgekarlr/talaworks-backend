-- Private receipt recovery; no grant and no mutation on lookup.
begin;
create function tw_identity.multipart_lookup_commit(
 p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 perform tw_identity.require_multipart_ledger();
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled for share;
 if not found then raise exception 'Multipart commit unavailable' using errcode='42501';end if;
 select * into s from tw_identity.multipart_upload_sessions where id=p_session and actor_id=tw_identity.actor();
 if not found or s.submission_id is distinct from p_submission or s.output_draft_id is distinct from p_draft
 or coalesce(s.applicant_reservation_id,s.output_reservation_id) is distinct from p_res
 or s.case_revision is distinct from p_case_revision or s.draft_revision is distinct from p_revision
 then raise exception 'Multipart scope unavailable' using errcode='42501';end if;
 -- Only a terminal committed ledger may enter the existing exact-replay
 -- branch. Its canonical marker is never cleared by the current lifecycle.
 -- Never call the commit function using evidence from an uncommitted ledger.
 if s.canonical_committed_at is not null then
  return tw_identity.multipart_commit_verified(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,
   s.transfer_attempt_id,s.object_id,s.destination_id,s.binding_fingerprint,s.binding_mode,s.finished_generation,
   s.expected_bytes,s.expected_sha256,floor(extract(epoch from s.expires_at)*1000)::bigint);
 end if;
 -- No receipt yet is not permission: revalidate current draft and actor,
 -- physical binding and cleanup exclusion using the established lock order.
 s:=tw_identity.multipart_context(p_session);
 if s.submission_id is distinct from p_submission or s.output_draft_id is distinct from p_draft
 or coalesce(s.applicant_reservation_id,s.output_reservation_id) is distinct from p_res
 or s.case_revision is distinct from p_case_revision or s.draft_revision is distinct from p_revision
 or s.canonical_committed_at is not null
 then raise exception 'Multipart state changed; refresh' using errcode='40001';end if;
 return null;
end $$;
revoke all on function tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
