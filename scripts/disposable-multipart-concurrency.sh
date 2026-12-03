#!/usr/bin/env bash
# Sourced only by the private disposable runner, inside a cloned test DB.
# No live provider requests; all immutable generation evidence is synthetic.
run_disposable_multipart_concurrency() {
  local dst=60000000-0000-4000-8000-000000000001 draft=80000000-0000-4000-8000-000000000001
  local outcase=80000000-0000-4000-8000-000000000002 outdraft=a0000000-0000-4000-8000-000000000001
  local slot=70000000-0000-4000-8000-000000000001 outslot=70000000-0000-4000-8000-000000000002
  local applicant owner manifest fp sid res commit_cmd lookup_cmd begin_cmd evidence release_cmd out_sid out_res out_commit
  fp="$(printf '%064d' 0 | tr 0 a)"
  applicant="set local request.jwt.claims='{\"sub\":\"00000000-0000-4000-8000-000000000002\",\"session_id\":\"10000000-0000-4000-8000-000000000002\"}';"
  owner="set local request.jwt.claims='{\"sub\":\"00000000-0000-4000-8000-000000000001\",\"session_id\":\"10000000-0000-4000-8000-000000000001\"}';"
  manifest="set local tw.runtime_destinations='[{\"destinationId\":\"$dst\",\"mode\":\"talaworks_managed\",\"fingerprint\":\"$fp\"}]';"
  admin <<'SQL'
begin;
\i tests/sql/multipart-fixture.sql
update tw_identity.data_intake_gate set multipart_sessions_enabled=true,multipart_cleanup_enabled=true,multipart_commit_enabled=true,multipart_committed_cleanup_enabled=true where singleton;
commit;
SQL

  # Create finished-but-uncommitted evidence through the same private ledger
  # commands as the rollback regression, never direct canonical marker writes.
  prepare_multipart() {
    local actor="$1" submission="$2" output="$3" revision="$4" slot_id="$5" provider="$6" reserve
    if [[ "$output" == null ]]; then
      reserve="(tw_identity.reserve_attachment('$submission',$revision,'$slot_id',gen_random_uuid(),5000001,'application/pdf',repeat('c',64))).id"
    else
      reserve="(tw_identity.reserve_output_attachment($output,$revision,'$slot_id',gen_random_uuid(),5000001,'application/pdf',repeat('c',64))->>'reservationId')::uuid"
    fi
    admin <<SQL
begin;
$actor
$manifest
do \$\$declare r uuid;s uuid;p jsonb;w tw_identity.multipart_upload_sessions%rowtype;begin
 r:=$reserve;
 p:=tw_identity.multipart_begin('$submission',$output,r,1+$revision-1,$revision);
 s:=(p->'progress'->>'sessionId')::uuid;
 perform tw_identity.multipart_record_started(s,'$provider');
 p:=tw_identity.multipart_claim_part(s,1,0,5000000,repeat('a',40),repeat('c',64));
 perform tw_identity.multipart_confirm_part(s,(p->>'partAttemptId')::uuid,'$provider',1,5000000,repeat('a',40));
 p:=tw_identity.multipart_claim_part(s,2,5000000,1,repeat('b',40),repeat('c',64));
 perform tw_identity.multipart_confirm_part(s,(p->>'partAttemptId')::uuid,'$provider',2,1,repeat('b',40));
 perform tw_identity.multipart_begin_finalize(s);
 select * into strict w from tw_identity.multipart_upload_sessions where id=s;
 perform tw_identity.multipart_record_evidence(s,w.transfer_attempt_id,w.object_id,w.destination_id,w.binding_fingerprint,w.binding_mode,'finish','$provider',null,null,w.expected_bytes,null,w.expected_sha256);
end \$\$;
commit;
SQL
  }
  commit_statement() {
    local session="$1"
    printf '%s' "select tw_identity.multipart_commit_verified(s.submission_id,s.output_draft_id,coalesce(s.applicant_reservation_id,s.output_reservation_id),s.case_revision,s.draft_revision,s.id,s.transfer_attempt_id,s.object_id,s.destination_id,s.binding_fingerprint,s.binding_mode,s.finished_generation,s.expected_bytes,s.expected_sha256,floor(extract(epoch from s.expires_at)*1000)::bigint) from tw_identity.multipart_upload_sessions s where s.id='$session';"
  }
  prepare_multipart "$applicant" "$draft" null 1 "$slot" fixture-race-applicant
  sid="$(admin -Atc "select id from tw_identity.multipart_upload_sessions where provider_file_id='fixture-race-applicant'")"
  res="$(admin -Atc "select applicant_reservation_id from tw_identity.multipart_upload_sessions where id='$sid'")"
  [[ "$sid" =~ ^[0-9a-f-]{36}$ && "$res" =~ ^[0-9a-f-]{36}$ ]]
  commit_cmd="$applicant $manifest $(commit_statement "$sid")"
  lookup_cmd="$applicant $manifest select tw_identity.multipart_lookup_commit('$draft',null,'$res',1,1,'$sid');"
  disposable_race multipart-duplicate-commit "$commit_cmd" "$commit_cmd" 40001 "Revision conflict"
  admin <<SQL
begin;
$applicant
$manifest
do \$\$begin
 if tw_identity.multipart_lookup_commit('$draft',null,'$res',1,1,'$sid')->>'revision' is distinct from '2'
 or (select count(*) from tw_identity.committed_attachments where reservation_id='$res')<>1
 or (select revision from tw_identity.data_submissions where id='$draft')<>2
 or tw_identity.destination_charged_bytes('$dst')<>5000001 then raise exception 'Duplicate commit invariant';end if;
end \$\$;
commit;
SQL
  disposable_race multipart-removal-before-receipt \
    "$applicant $manifest select tw_identity.request_attachment_removal('$draft','$res',2,true);" \
    "$lookup_cmd" 40001 "Revision conflict"
  begin_cmd="select tw_identity.multipart_begin_cleanup('$sid','$dst','$fp','talaworks_managed')->>'action';"
  disposable_race multipart-single-delete "$begin_cmd" "$begin_cmd" success ""
  grep -Fxq delete "$work/race-multipart-single-delete/first.log"
  grep -Fxq verify_absence "$work/race-multipart-single-delete/second.log"
  evidence="s.id,s.cleanup_key,s.transfer_attempt_id,s.object_id,s.destination_id,s.binding_fingerprint,s.binding_mode,s.provider_file_id,s.cleanup_kind"
  release_cmd="select tw_identity.multipart_release_capacity($evidence) from tw_identity.multipart_upload_sessions s where s.id='$sid';"
  admin -c "select tw_identity.multipart_record_cleanup_absent($evidence) from tw_identity.multipart_upload_sessions s where s.id='$sid';"
  [[ "$(admin -Atc "select tw_identity.destination_charged_bytes('$dst')")" == 5000001 ]]
  disposable_race multipart-double-release "$release_cmd" "$release_cmd" success ""
  admin <<SQL
do \$\$begin
 if tw_identity.destination_charged_bytes('$dst')<>0
 or (select revision from tw_identity.data_submissions where id='$draft')<>4
 or not exists(select 1 from tw_identity.attachment_reservations where id='$res' and multipart_cleanup_session_id='$sid' and released_at is not null)
 or not exists(select 1 from tw_identity.attachment_transfer_attempts where reservation_id='$res' and state='committed' and generation='fixture-race-applicant') then raise exception 'Double release invariant';end if;
end \$\$;
SQL
  # Staff uses the independent output-draft revision, not the case revision.
  prepare_multipart "$owner" "$outcase" "'$outdraft'::uuid" 1 "$outslot" fixture-race-staff
  out_sid="$(admin -Atc "select id from tw_identity.multipart_upload_sessions where provider_file_id='fixture-race-staff'")"
  out_res="$(admin -Atc "select output_reservation_id from tw_identity.multipart_upload_sessions where id='$out_sid'")"
  [[ "$out_sid" =~ ^[0-9a-f-]{36}$ && "$out_res" =~ ^[0-9a-f-]{36}$ ]]
  out_commit="$owner $manifest $(commit_statement "$out_sid")"
  disposable_race multipart-staff-duplicate "$out_commit" "$out_commit" 40001 "Output revision conflict"
  admin <<SQL
do \$\$begin
 if (select revision from tw_identity.approval_output_drafts where id='$outdraft')<>2
 or (select revision from tw_identity.data_submissions where id='$outcase')<>1
 or not exists(select 1 from tw_identity.approval_output_reservations where id='$out_res' and committed_at is not null and attachment_id is not null)
 or tw_identity.destination_charged_bytes('$dst')<>5000001 then raise exception 'Staff commit invariant';end if;
end \$\$;
SQL
  # Revocation locks the same parent before changing allowlist membership.
  # A fresh applicant claim has enough capacity, but must not commit after
  # eligibility is removed while its transaction waits on that parent lock.
  prepare_multipart "$applicant" "$draft" null 4 "$slot" fixture-race-revoked
  sid="$(admin -Atc "select id from tw_identity.multipart_upload_sessions where provider_file_id='fixture-race-revoked'")"
  [[ "$sid" =~ ^[0-9a-f-]{36}$ ]]
  commit_cmd="$applicant $manifest $(commit_statement "$sid")"
  disposable_race multipart-revoke-before-commit \
    "select id from tw_identity.organizations where id='20000000-0000-4000-8000-000000000001' for update; delete from tw_identity.group_applicants where group_id='30000000-0000-4000-8000-000000000001' and principal_id='00000000-0000-4000-8000-000000000002';" \
    "$commit_cmd" 42501 "Access denied"
  admin <<SQL
do \$\$begin
 if (select revision from tw_identity.data_submissions where id='$draft')<>4
 or exists(select 1 from tw_identity.multipart_upload_sessions where id='$sid' and canonical_committed_at is not null)
 or tw_identity.destination_charged_bytes('$dst')<>10000002 then raise exception 'Revoked commit invariant';end if;
end \$\$;
SQL
  echo "Disposable multipart concurrency completed: six overlapping transaction scenarios."
}
