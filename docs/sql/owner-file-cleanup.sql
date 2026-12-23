-- Owner review for personal, unreleased single-file outputs of closed cases.
-- No provider credentials, quota release, reservation mutation or cleanup switch changes here.
SET LOCAL lock_timeout='3s';
CREATE FUNCTION tw_identity.owner_file_cleanup_v1(p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $fn$
DECLARE
 actor uuid:=tw_identity.actor(); org uuid:=(p_input->>'organizationId')::uuid;
 op text:=p_input->>'action'; target uuid; draft uuid; rev integer;
 ready boolean; rows_json jsonb;
BEGIN
 IF actor IS NULL OR org IS NULL OR jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR op IS NULL OR op NOT IN ('list','request')
 OR (op='list' AND p_input-ARRAY['action','organizationId']<>'{}'::jsonb)
 OR (op='request' AND (p_input-ARRAY['action','organizationId','fileId','revision','confirm']<>'{}'::jsonb
 OR p_input->'confirm' IS DISTINCT FROM 'true'::jsonb OR jsonb_typeof(p_input->'revision') IS DISTINCT FROM 'number'))
 THEN RAISE EXCEPTION 'Invalid command' USING errcode='22023';END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=actor
   WHERE o.id=org AND o.owner_id=actor AND o.status='active' AND m.status='active')
 THEN RAISE EXCEPTION 'Owner required' USING errcode='42501';END IF;
 SELECT attachment_cleanup_enabled AND managed_cleanup_worker_enabled AND staff_output_cleanup_worker_enabled
 INTO ready FROM tw_identity.data_intake_gate WHERE singleton FOR SHARE;
 IF op='request' THEN
  IF ready IS DISTINCT FROM true THEN RAISE EXCEPTION 'Removal offline' USING errcode='42501'; END IF;
  target:=(p_input->>'fileId')::uuid;
  rev:=(p_input->>'revision')::integer;
  IF target IS NULL OR rev IS NULL OR rev<1 THEN RAISE EXCEPTION 'Invalid selection' USING errcode='22023'; END IF;
  PERFORM tw_identity.storage_lock_budget_v2();
  PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=actor
   WHERE o.id=org AND o.owner_id=actor AND o.status='active' AND m.status='active' FOR UPDATE OF o,m;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;
  SELECT d.id INTO draft FROM tw_identity.approval_output_reservations r
   JOIN tw_identity.approval_output_drafts d ON d.id=r.draft_id AND d.author_id=actor
   JOIN tw_identity.data_submissions s ON s.id=d.submission_id AND s.org_id=org WHERE r.id=target;
  IF NOT FOUND THEN RAISE EXCEPTION 'Unavailable' USING errcode='42501'; END IF;
  PERFORM tw_identity.lock_output_draft(draft);
  PERFORM 1 FROM tw_identity.approval_output_reservations r JOIN tw_identity.storage_attempts_v2 a ON a.attempt_id=r.attempt_id
   JOIN tw_identity.data_case_workflow w ON w.submission_id=a.submission_id
   WHERE r.id=target AND r.draft_id=draft AND w.state='closed' FOR UPDATE OF r,a,w;
  IF NOT FOUND THEN RAISE EXCEPTION 'Unavailable' USING errcode='42501'; END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('fileId',x.id,'revision',x.revision,
  'group',x.group_name,'bytes',x.expected_bytes::text,'createdAt',x.committed_at,
  'pending',x.pending) ORDER BY x.committed_at DESC,x.id),'[]'::jsonb) INTO rows_json FROM (
  SELECT r.id,d.revision,g.name AS group_name,r.expected_bytes,r.committed_at,r.cleanup_key IS NOT NULL AS pending
  FROM tw_identity.approval_output_reservations r
  JOIN tw_identity.approval_output_drafts d ON d.id=r.draft_id AND d.author_id=actor
  JOIN tw_identity.data_submissions s ON s.id=d.submission_id AND s.org_id=org AND s.status='submitted' AND s.applicant_id<>actor
  JOIN tw_identity.data_case_workflow w ON w.submission_id=s.id AND w.state='closed' AND w.closed_at IS NOT NULL
  JOIN tw_identity.groups g ON g.id=s.group_id AND g.org_id=org
  JOIN tw_identity.attachment_destinations dest ON dest.id=r.destination_id AND dest.org_id=org AND dest.group_id=g.id AND dest.mode='talaworks_managed'
  JOIN tw_identity.storage_attempts_v2 a ON a.attempt_id=r.attempt_id AND a.actor_id=actor
   AND a.output_reservation_id=r.id AND a.output_draft_id=d.id AND a.submission_id=s.id AND a.object_id=r.object_id
   AND a.destination_id=dest.id AND a.generation=r.generation AND a.mode=dest.mode AND a.transfer_kind='single'
   AND a.expected_bytes=r.expected_bytes AND a.phase='stored' AND a.published_at IS NOT NULL AND a.cleaned_at IS NULL AND a.recovery_frozen_at IS NULL
  WHERE r.committed_at IS NOT NULL AND r.released_at IS NULL AND r.multipart_cleanup_session_id IS NULL
   AND tw_identity.physical_binding_matches(dest.id,a.mode,a.fingerprint)
   AND NOT EXISTS(SELECT 1 FROM tw_identity.approval_output_releases rel WHERE rel.draft_id=d.id)
   AND NOT EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions ms WHERE ms.output_reservation_id=r.id)
   AND (op='list' OR (r.id=target AND d.id=draft AND d.revision=rev AND r.cleanup_key IS NULL AND r.cleanup_requested_at IS NULL))
  ORDER BY (r.cleanup_key IS NOT NULL),r.committed_at DESC,r.id LIMIT 100
 ) x;
 IF op='list' THEN
  RETURN jsonb_build_object('organizationId',org,'available',coalesce(ready,false),'files',rows_json);
 END IF;
 IF jsonb_array_length(rows_json)<>1 THEN RAISE EXCEPTION 'File changed' USING errcode='40001';END IF;
 PERFORM tw_identity.request_output_cleanup(draft,target,rev);
 RETURN jsonb_build_object('organizationId',org,'fileId',target,'status','pending');
END $fn$;
CREATE FUNCTION public.tw_owner_file_cleanup(p_input jsonb) RETURNS jsonb
 LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_identity.owner_file_cleanup_v1(p_input)
$rpc$;
REVOKE ALL ON FUNCTION public.tw_owner_file_cleanup(jsonb),tw_identity.owner_file_cleanup_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.tw_owner_file_cleanup(jsonb),tw_identity.owner_file_cleanup_v1(jsonb) TO authenticated;
