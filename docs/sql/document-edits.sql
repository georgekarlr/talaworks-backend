-- Verified changes to applicant documents in managed interactive applications.
-- Apply in one transaction after group-dashboard. Keep legacy cleanup disabled.
set local lock_timeout='4s';
create table tw_identity.document_edits_v1(
 id uuid primary key default gen_random_uuid(),
 old_id uuid not null references tw_identity.attachment_reservations(id),
 original uuid not null references tw_identity.committed_attachments(id),
 actor_id uuid not null, revision integer not null check(revision>0),
 operation text not null check(operation in ('remove','replace')),
 created_at timestamptz not null default clock_timestamp(),
 switched_at timestamptz, observed_at timestamptz, evidence text,
 check((observed_at is null)=(evidence is null) and (observed_at is null or switched_at is not null))
);
alter table tw_identity.document_edits_v1 enable row level security;
revoke all on tw_identity.document_edits_v1 from public,anon,authenticated,service_role;
create unique index document_edits_switch_v1 on tw_identity.document_edits_v1(old_id) where switched_at is not null;
create index document_edits_old_v1 on tw_identity.document_edits_v1(old_id,revision);

-- A replacement is tied to an individual original and exact application revision.
create function tw_identity.edit_permitted_v1(s tw_identity.data_submissions, original uuid)
returns boolean language sql stable set search_path='' as $$
 select coalesce(s.interactive_state is not null and (s.status='draft' or
  (s.status='submitted' and s.interactive_state ? 'request' and s.interactive_state->'requestedFiles' ? original::text
   and exists(select from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state='in_review'))),false)
$$;
create function tw_identity.edit_intent_v1(s tw_identity.data_submissions,k uuid,slot uuid)
returns boolean language sql stable set search_path='' as $$
 select exists(select from tw_identity.document_edits_v1 j
 join tw_identity.attachment_reservations x on x.id=j.old_id
 where j.id=k and j.revision=s.revision and j.actor_id=s.applicant_id and j.operation='replace'
 and j.switched_at is null and j.created_at>now()-interval '10 minutes' and x.submission_id=s.id
 and x.slot_id=slot and x.applicant_id=s.applicant_id and x.rule_version=s.rule_version
 and x.cleanup_requested_at is null and x.released_at is null and tw_identity.edit_permitted_v1(s,j.original))
$$;
-- Only a verified replacement commit or an explicit draft removal can make a target unavailable.
create function tw_identity.switch_document_v1(k uuid, sid uuid, rev int, slot uuid, op text)
returns void language plpgsql set search_path='' as $$
declare j tw_identity.document_edits_v1%rowtype; s tw_identity.data_submissions%rowtype;
begin
 select * into strict s from tw_identity.data_submissions where id=sid and revision=rev for update;
 select * into strict j from tw_identity.document_edits_v1 where id=k and operation=op and revision=rev
  and actor_id=s.applicant_id and switched_at is null for update;
 if not tw_identity.edit_permitted_v1(s,j.original) or (op='remove' and s.status<>'draft') then
  raise exception 'File change unavailable' using errcode='42501';end if;
 update tw_identity.attachment_reservations set cleanup_key=k,cleanup_requested_at=clock_timestamp()
  where id=j.old_id and submission_id=sid and slot_id=slot and released_at is null and cleanup_requested_at is null;
 if not found then raise exception 'Document changed' using errcode='40001';end if;
 update tw_identity.document_edits_v1 set switched_at=clock_timestamp() where id=k;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(s.applicant_id,s.org_id,'document_'||op,s.id);
end $$;

CREATE OR REPLACE FUNCTION tw_identity.document_target_v1(p_res uuid, p_pending boolean)
 RETURNS tw_identity.storage_attempts_v2
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE r tw_identity.attachment_reservations%rowtype;s tw_identity.data_submissions%rowtype;a tw_identity.storage_attempts_v2%rowtype;
BEGIN
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=p_res;
 PERFORM 1 FROM tw_identity.organizations WHERE id=r.org_id AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.groups WHERE org_id=r.org_id AND id=r.group_id FOR UPDATE;
 SELECT * INTO STRICT s FROM tw_identity.data_submissions WHERE id=r.submission_id AND org_id=r.org_id AND group_id=r.group_id AND applicant_id=r.applicant_id AND status in ('draft','submitted') FOR UPDATE;
 PERFORM 1 FROM tw_identity.attachment_destinations WHERE id=r.destination_id AND org_id=r.org_id AND group_id=r.group_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=p_res FOR UPDATE;
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE applicant_reservation_id=r.id FOR UPDATE;
 IF r.released_at IS NOT NULL OR (p_pending IS DISTINCT FROM (r.cleanup_requested_at IS NOT NULL))
 OR a.submission_id<>r.submission_id OR a.actor_id<>r.applicant_id OR a.destination_id<>r.destination_id OR a.object_id<>r.object_id
 OR a.phase<>'stored' OR a.published_at IS NULL OR a.generation IS NULL OR a.recovery_frozen_at IS NOT NULL OR a.cleaned_at IS NOT NULL
 OR (a.expected_bytes,a.expected_sha256,a.expected_mime) IS DISTINCT FROM (r.expected_bytes,r.expected_sha256,r.expected_mime)
 OR tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) IS DISTINCT FROM true
 OR EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions m WHERE m.object_id=a.object_id OR m.applicant_reservation_id=r.id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_transfer_attempts t JOIN tw_identity.committed_attachments c ON c.reservation_id=t.reservation_id WHERE t.reservation_id=r.id AND t.attempt_id=a.attempt_id AND t.state='committed' AND t.generation=a.generation AND c.id::text=a.publication_receipt->>'attachmentId')
 OR (SELECT count(*) FROM tw_identity.storage_dispatch_v2 d WHERE d.attempt_id=a.attempt_id)<>(CASE WHEN a.transfer_kind='single' THEN 1 ELSE a.part_count+2 END)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2 d WHERE d.attempt_id=a.attempt_id AND (d.state<>'acknowledged' OR d.result_digest IS NULL))
 THEN RAISE EXCEPTION 'Removal target not confirmed' USING errcode='40001';END IF;
 RETURN a;
END $function$;

-- The Worker signs a separate, short-lived observation after verifying exact generation absence.
create function tw_identity.document_edit_rpc_v1(p_body text,p_mac text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 uid uuid:=tw_identity.actor(); req jsonb; cmd text; rev int; att uuid; stamp timestamptz;
 s tw_identity.data_submissions%rowtype; x tw_identity.attachment_reservations%rowtype;
 a tw_identity.storage_attempts_v2%rowtype; j tw_identity.document_edits_v1%rowtype;
 ts bigint:=floor(extract(epoch from clock_timestamp())); k bytea; mac bytea; supplied bytea; diff integer:=0;
 bucket jsonb; target jsonb; digest text; pending boolean;
begin
 if uid is null or p_body is null or octet_length(p_body)>4096 or p_mac is null or p_mac!~'^[0-9a-f]{64}$'
 then raise exception 'Access denied' using errcode='42501';end if;
 select material into strict k from tw_attachment_http_private.owner_file_key_v1 where singleton;
 mac:=extensions.hmac(convert_to('application-document-v1'||chr(10)||p_body,'UTF8'),k,'sha256');
 supplied:=decode(p_mac,'hex');
 for i in 0..31 loop diff:=diff | (get_byte(mac,i) # get_byte(supplied,i));end loop;
 if diff<>0 then raise exception 'Access denied' using errcode='42501';end if;
 req:=p_body::jsonb; cmd:=req->>'action'; rev:=(req->>'revision')::int; att:=(req->>'attachmentId')::uuid;
 if req->>'session' is null or req->>'session' is distinct from auth.jwt()->>'session_id'
  or (req->>'actor')::uuid is distinct from uid or (req->>'expires')::bigint is null
  or (req->>'expires')::bigint not between ts and ts+60 or rev is null or att is null
  or cmd is null or cmd not in ('replace','remove','resume','finish','cancel') or req->'confirm' is distinct from 'true'::jsonb
 then raise exception 'Access denied' using errcode='42501';end if;
 delete from tw_attachment_http_private.owner_file_nonce_v1 where expires<ts;
 insert into tw_attachment_http_private.owner_file_nonce_v1 values ((req->>'nonce')::uuid,(req->>'expires')::bigint);
 perform tw_identity.require_attachment_planning();
 perform tw_identity.storage_lock_budget_v2();
 perform 1 from tw_identity.organizations where id=(req->>'organizationId')::uuid and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=(req->>'organizationId')::uuid and id=(req->>'groupId')::uuid and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into s from tw_identity.data_submissions where id=(req->>'submissionId')::uuid
  and org_id=(req->>'organizationId')::uuid and group_id=(req->>'groupId')::uuid
  and applicant_id=uid and interactive_state is not null for update;
 if not found or not tw_identity.edit_permitted_v1(s,att) then raise exception 'Access denied' using errcode='42501';end if;
 if s.revision<>rev then raise exception 'Revision conflict' using errcode='40001';end if;
 select r.* into x from tw_identity.attachment_reservations r join tw_identity.committed_attachments c on c.reservation_id=r.id
  where r.submission_id=s.id and r.applicant_id=uid and r.org_id=s.org_id and r.group_id=s.group_id
   and r.rule_version=s.rule_version and c.id=att and r.released_at is null;
 if not found then raise exception 'Document unavailable' using errcode='42501';end if;
 pending:=cmd in ('resume','finish');
 a:=tw_identity.document_target_v1(x.id,pending);
 if a.mode<>'talaworks_managed' then raise exception 'Managed files only' using errcode='42501';end if;
 if cmd='cancel' then
  update tw_identity.attachment_reservations r set released_at=clock_timestamp(),release_reason='never_claimed'
    from tw_identity.document_edits_v1 e where r.request_key=e.id and e.old_id=x.id and e.actor_id=uid and e.switched_at is null
    and r.submission_id=s.id and r.applicant_id=uid and r.released_at is null
    and tw_identity.unclaimed_file_reservation_v3('applicant',r.id,r.object_id);
  if not found then raise exception 'Already claimed' using errcode='40001';end if;
  update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=s.id;
  return jsonb_build_object('status','cancelled');
 end if;
 if not pending then
  if cmd='remove' and s.status<>'draft' then raise exception 'Draft only' using errcode='42501';end if;
  if exists(select from tw_identity.attachment_reservations r where r.submission_id=s.id and r.released_at is null
   and (r.cleanup_requested_at is not null or not exists(select from tw_identity.committed_attachments c where c.reservation_id=r.id)))
  then raise exception 'Resolve outstanding transfer' using errcode='40001';end if;
  if cmd='replace' then
   select * into j from tw_identity.document_edits_v1 e where e.old_id=x.id and e.actor_id=uid and e.revision=rev
    and e.operation='replace' and e.switched_at is null and e.created_at>now()-interval '2 minutes'
    and not exists(select from tw_identity.attachment_reservations r where r.submission_id=s.id and r.request_key=e.id);
   if found then return jsonb_build_object('status','prepared','key',j.id);end if;
  end if;
  delete from tw_identity.document_edits_v1 e where e.old_id=x.id and e.switched_at is null and e.created_at<now()-interval '10 minutes'
   and not exists(select from tw_identity.attachment_reservations r where r.submission_id=s.id and r.request_key=e.id);
  insert into tw_identity.document_edits_v1(old_id,original,actor_id,revision,operation) values(x.id,att,uid,rev,cmd) returning * into j;
  if cmd='replace' then return jsonb_build_object('status','prepared','key',j.id);end if;
  perform tw_identity.switch_document_v1(j.id,s.id,rev,x.slot_id,'remove');
  update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=s.id;
  rev:=rev+1;
 else
  select * into strict j from tw_identity.document_edits_v1 where id=x.cleanup_key and old_id=x.id and original=att
   and actor_id=uid and switched_at is not null and observed_at is null for update;
 end if;
 select jsonb_build_object('accountId',account_id,'bucketId',bucket_id) into strict bucket
  from tw_attachment_http_private.managed_bucket_v1 where singleton and bucket_name='talaworks-production';
 target:=bucket||jsonb_build_object('job',j.id,'reservationId',x.id,'revision',rev,'destinationId',a.destination_id,'objectId',a.object_id,'generation',a.generation);
 digest:=encode(sha256(convert_to(target::text,'UTF8')),'hex');
 if cmd<>'finish' then return target||jsonb_build_object('status','pending','digest',digest);end if;
 if req->>'digest' is distinct from digest then raise exception 'Observation conflict' using errcode='40001';end if;
 stamp:=clock_timestamp();
 update tw_identity.document_edits_v1 set observed_at=stamp,evidence=digest where id=j.id;
 update tw_identity.storage_attempts_v2 set recovery_frozen_at=stamp,cleaned_at=stamp
  where attempt_id=a.attempt_id and cleaned_at is null and recovery_frozen_at is null;
 if not found then raise exception 'Observation conflict' using errcode='40001';end if;
 update tw_identity.attachment_reservations set released_at=stamp,release_reason='verified_absent'
  where id=x.id and released_at is null and cleanup_key=j.id;
 if not found then raise exception 'Release conflict' using errcode='40001';end if;
 update tw_identity.data_submissions set revision=revision+1,updated_at=stamp where id=s.id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(uid,s.org_id,'attachment_cleanup_completed',s.id);
 return jsonb_build_object('status','released');
end $$;
create function public.tw_document_edit_v1(p_body text,p_mac text) returns jsonb language sql set search_path=''
 as $$select tw_identity.document_edit_rpc_v1(p_body,p_mac)$$;
CREATE OR REPLACE FUNCTION tw_identity.storage_guard_attempt_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF tg_op='INSERT' THEN
  IF new.phase<>'reserved' OR new.generation IS NOT NULL OR new.provider_session IS NOT NULL OR new.published_at IS NOT NULL OR new.publication_receipt IS NOT NULL OR new.recovery_frozen_at IS NOT NULL OR new.cleaned_at IS NOT NULL
  THEN RAISE EXCEPTION 'Attempt initial state denied' USING errcode='40001';END IF;
  RETURN new;
 END IF;
 IF old.applicant_reservation_id is not null and old.published_at is not null and old.phase='stored'
 and old.cleaned_at is null and old.recovery_frozen_at is null and new.cleaned_at=new.recovery_frozen_at
 and (to_jsonb(new)-array['recovery_frozen_at','cleaned_at','reservation_kind','reservation_key'])
  is not distinct from (to_jsonb(old)-array['recovery_frozen_at','cleaned_at','reservation_kind','reservation_key'])
 and exists(select from tw_identity.document_edits_v1 j join tw_identity.attachment_reservations x on x.id=j.old_id
  where j.id=x.cleanup_key and j.old_id=old.applicant_reservation_id and j.observed_at=new.cleaned_at
  and j.actor_id=old.actor_id and x.object_id=old.object_id and x.destination_id=old.destination_id and x.released_at is null
  and x.submission_id=old.submission_id and j.evidence is not null and x.cleanup_requested_at is not null)
 then return new;end if;
 IF (new.attempt_id,new.applicant_reservation_id,new.output_reservation_id,new.output_draft_id,new.submission_id,new.actor_id,new.session_id,new.destination_id,new.fingerprint,new.mode,new.object_id,new.slot_id,new.draft_revision,new.case_revision,new.expected_bytes,new.expected_sha256,new.expected_mime,new.transfer_kind,new.part_bytes,new.part_count,new.created_at,new.expires_at)
 IS DISTINCT FROM
 (old.attempt_id,old.applicant_reservation_id,old.output_reservation_id,old.output_draft_id,old.submission_id,old.actor_id,old.session_id,old.destination_id,old.fingerprint,old.mode,old.object_id,old.slot_id,old.draft_revision,old.case_revision,old.expected_bytes,old.expected_sha256,old.expected_mime,old.transfer_kind,old.part_bytes,old.part_count,old.created_at,old.expires_at)
 OR (old.generation IS NOT NULL AND new.generation IS DISTINCT FROM old.generation)
 OR (old.provider_session IS NOT NULL AND new.provider_session IS DISTINCT FROM old.provider_session)
 OR (old.phase IN ('uncertain','stored') AND new.phase IS DISTINCT FROM old.phase)
 OR (old.phase='executing' AND new.phase='reserved')
 OR (old.published_at IS NOT NULL AND (new.published_at,new.publication_receipt) IS DISTINCT FROM (old.published_at,old.publication_receipt))
 OR (new.cleaned_at IS DISTINCT FROM old.cleaned_at AND NOT tw_identity.removal_attempt_finalization_allowed_v3(old,new))
 OR (old.published_at IS NOT NULL AND new.recovery_frozen_at IS DISTINCT FROM old.recovery_frozen_at AND NOT tw_identity.removal_attempt_finalization_allowed_v3(old,new))
 OR (old.recovery_frozen_at IS NOT NULL AND (to_jsonb(new)-ARRAY['reservation_kind','reservation_key']) IS DISTINCT FROM (to_jsonb(old)-ARRAY['reservation_kind','reservation_key']))
 THEN RAISE EXCEPTION 'Attempt history immutable' USING errcode='40001';END IF;
 RETURN new;
END $function$;
CREATE OR REPLACE FUNCTION tw_identity.storage_retain_attempt_charge_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF tg_op='UPDATE' THEN
  IF new.released_at IS NOT DISTINCT FROM old.released_at THEN RETURN new;END IF;
 END IF;
 IF tg_table_schema<>'tw_identity' OR tg_table_name NOT IN ('attachment_reservations','approval_output_reservations') THEN RAISE EXCEPTION 'Unexpected retention trigger';END IF;
 -- Only the exact atomic finalization can release a previously attempted
 -- applicant file. Preserve the historic reservation/attempt/receipt rows.
 IF tg_op='UPDATE' AND tg_table_name='attachment_reservations'
 AND old.released_at IS NULL AND new.released_at IS NOT NULL
 THEN
  if new.release_reason='verified_absent' and
   (to_jsonb(new)-array['released_at','release_reason']) is not distinct from (to_jsonb(old)-array['released_at','release_reason'])
   and exists(select from tw_identity.document_edits_v1 j join tw_identity.storage_attempts_v2 a on a.applicant_reservation_id=j.old_id
    where j.id=old.cleanup_key and j.old_id=old.id and j.observed_at=new.released_at and j.evidence is not null
     and a.cleaned_at=j.observed_at and a.recovery_frozen_at=j.observed_at and a.published_at is not null
     and a.object_id=old.object_id and a.destination_id=old.destination_id and a.submission_id=old.submission_id)
  then return new;end if;
  IF tw_identity.removal_reservation_finalization_allowed_v3(old.id,to_jsonb(old),to_jsonb(new)) THEN RETURN new;END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a WHERE (tg_table_name='attachment_reservations' AND a.applicant_reservation_id=old.id) OR (tg_table_name='approval_output_reservations' AND a.output_reservation_id=old.id) OR a.object_id=old.object_id)
 THEN RAISE EXCEPTION 'Attempted reservation capacity retained' USING errcode='40001';END IF;
 IF tg_op='DELETE' THEN RETURN old;END IF;RETURN new;
END $function$;
CREATE OR REPLACE FUNCTION tw_identity.reserve_attachment(p_submission uuid, p_revision integer, p_slot uuid, p_key uuid, p_bytes bigint, p_mime text, p_sha256 text)
 RETURNS tw_identity.attachment_reservations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); org uuid; grp uuid; draft tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; dst tw_identity.attachment_destinations%rowtype; prior tw_identity.attachment_reservations%rowtype; slot jsonb; used numeric; n bigint; replacing boolean;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled) then raise exception 'Reservations unavailable' using errcode='42501';end if;
 if p_submission is null or p_slot is null or p_key is null or p_bytes is null or p_bytes not between 1 and 10485760 or p_mime is null or p_mime not in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain') or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' then raise exception 'Invalid reservation' using errcode='22023';end if;
 select org_id,group_id into org,grp from tw_identity.data_submissions where id=p_submission and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=org and id=grp and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into draft from tw_identity.data_submissions where id=p_submission and applicant_id=a and status in ('draft','submitted') for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 replacing:=tw_identity.edit_intent_v1(draft,p_key,p_slot);
 if (draft.status='submitted' and not replacing) or (draft.status='draft' and not tw_identity.native_applicant_eligible(org,grp))
  or (not replacing and exists(select from tw_identity.document_edits_v1 j where j.id=p_key)) then raise exception 'Access denied' using errcode='42501';end if;
 if p_revision is null or p_revision<>draft.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 if draft.status='draft' and not tw_identity.live_version_v1(org,grp,draft.rule_version) then raise exception 'Rules changed' using errcode='40001';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=org and group_id=grp and rule_version=draft.rule_version;
 if not found or not exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=org and p.group_id=grp and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots) then raise exception 'File rules unavailable' using errcode='42501';end if;
 select f into slot from jsonb_array_elements(v.slots) f where (f->>'slotId')::uuid=p_slot;
 if not found or p_bytes>coalesce((slot->>'maxBytes')::bigint,9223372036854775807::bigint) or not (slot->'allowedMimeTypes' ? p_mime) then raise exception 'Slot constraints' using errcode='22023';end if;
 select * into dst from tw_identity.attachment_destinations where org_id=org and group_id=grp and id=v.destination_id and mode=v.mode and enabled and verified_at is not null for update;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 select * into prior from tw_identity.attachment_reservations where submission_id=p_submission and request_key=p_key;
 if found then
  if prior.released_at is not null or prior.cleanup_requested_at is not null or prior.slot_id<>p_slot or prior.expected_bytes<>p_bytes or prior.expected_mime<>p_mime or prior.expected_sha256<>p_sha256 or prior.expires_at<=clock_timestamp() then raise exception 'Reservation key conflict or expired' using errcode='40001';end if;
  return prior;
 end if;
 select count(*) into n from tw_identity.attachment_reservations where submission_id=p_submission and slot_id=p_slot and released_at is null;
 if replacing and exists(select from tw_identity.attachment_reservations x where x.submission_id=p_submission and x.released_at is null
  and (x.cleanup_requested_at is not null or not exists(select from tw_identity.committed_attachments c where c.reservation_id=x.id)))
 then raise exception 'Another transfer pending' using errcode='40001';end if;
 if replacing then n:=n-1;end if;
 if n>=coalesce((slot->>'maxFiles')::bigint,9223372036854775807::bigint) then raise exception 'Slot capacity exceeded' using errcode='40001';end if;
 used:=tw_identity.destination_charged_bytes(dst.id);
 if used+p_bytes>dst.quota_bytes and not tw_identity.admit_pool_v1(dst.id,p_bytes) then raise exception 'Storage capacity exceeded' using errcode='40001';end if;
 insert into tw_identity.attachment_reservations(org_id,group_id,rule_version,destination_id,submission_id,applicant_id,slot_id,request_key,expected_bytes,expected_sha256,expected_mime,expires_at)
 values(org,grp,v.rule_version,dst.id,p_submission,a,p_slot,p_key,p_bytes,p_sha256,p_mime,clock_timestamp()+interval '5 minutes') returning * into prior;
 return prior;
end $function$;
CREATE OR REPLACE FUNCTION tw_identity.attachment_transfer_context(p_res uuid, p_revision integer)
 RETURNS tw_identity.attachment_reservations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); r tw_identity.attachment_reservations%rowtype; d tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; q bigint; used numeric;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.attachment_reservations where id=p_res and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=r.org_id and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=r.org_id and id=r.group_id and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into d from tw_identity.data_submissions where id=r.submission_id and applicant_id=a and org_id=r.org_id and group_id=r.group_id and status in ('draft','submitted') for update;
 if not found or (d.status='draft' and not tw_identity.native_applicant_eligible(r.org_id,r.group_id))
  or (d.status='submitted' and not (tw_identity.edit_intent_v1(d,r.request_key,r.slot_id)
   or exists(select from tw_identity.document_edits_v1 j where j.id=r.request_key and j.switched_at is not null
    and j.revision+1=d.revision and j.actor_id=a and tw_identity.edit_permitted_v1(d,j.original)))) then raise exception 'Access denied' using errcode='42501';end if;
 if p_revision is null or d.revision<>p_revision or d.rule_version<>r.rule_version or (d.status='draft' and not tw_identity.live_version_v1(r.org_id,r.group_id,r.rule_version)) then raise exception 'Revision conflict' using errcode='40001';end if;
 select * into strict r from tw_identity.attachment_reservations where id=p_res and applicant_id=a for update;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version and destination_id=r.destination_id;
 if not found or not exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots) then raise exception 'File rules unavailable' using errcode='42501';end if;
 select quota_bytes into q from tw_identity.attachment_destinations where id=r.destination_id and org_id=r.org_id and group_id=r.group_id and mode=v.mode and enabled and verified_at is not null for update;
 if not found or not tw_identity.configured_destination_accepts_new_files(r.destination_id) then raise exception 'Destination unavailable' using errcode='42501';end if;
 used:=tw_identity.destination_charged_bytes(r.destination_id);
 if r.released_at is not null or r.cleanup_requested_at is not null or used>q or r.expires_at<=clock_timestamp() then raise exception 'Reservation unavailable' using errcode='40001';end if;
 return r;
end $function$;
CREATE OR REPLACE FUNCTION tw_identity.commit_verified_attachment(p_res uuid, p_attempt uuid, p_revision integer, p_object uuid, p_generation text, p_bytes bigint, p_sha256 text, p_mime text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype; c tw_identity.committed_attachments%rowtype;
begin
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id and attempt_id=p_attempt and draft_revision=p_revision and state='stored' for update;
 if not found or p_object is distinct from r.object_id or p_generation is distinct from t.generation or p_bytes is distinct from r.expected_bytes or p_sha256 is distinct from r.expected_sha256 or p_mime is distinct from r.expected_mime then raise exception 'Verification mismatch' using errcode='42501';end if;
 -- Trusted service evidence only, never a browser-supplied clean flag.
 insert into tw_identity.committed_attachments(reservation_id) values(r.id) returning * into c;
 update tw_identity.attachment_transfer_attempts set state='committed',committed_at=c.committed_at where reservation_id=r.id;
 if exists(select from tw_identity.document_edits_v1 j where j.id=r.request_key) then
  perform tw_identity.switch_document_v1(r.request_key,r.submission_id,p_revision,r.slot_id,'replace');
 end if;
 update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=r.submission_id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(r.applicant_id,r.org_id,'attachment_committed',r.submission_id);
 return jsonb_build_object('attachmentId',c.id,'submissionId',r.submission_id,'slotId',r.slot_id,'revision',p_revision+1,'bytes',r.expected_bytes,'mime',r.expected_mime);
end
$function$;
CREATE OR REPLACE FUNCTION tw_identity.attachment_read_scope(p_submission uuid)
 RETURNS tw_identity.data_submissions
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; role_name text;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_downloads_enabled) then raise exception 'Downloads unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and (status='submitted' or (status='draft' and applicant_id=a and interactive_state is not null));
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 if r.applicant_id<>a then
  role_name:=tw_identity.data_staff_role(r.org_id,r.group_id,a);
  if role_name is null or role_name not in ('Owner','Manager','Processor','Approver','Viewer') then raise exception 'Access denied' using errcode='42501';end if;
 end if;
 return r;
end $function$;
CREATE OR REPLACE FUNCTION tw_identity.flow_command_v1(p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); o uuid:=(p_input->>'organizationId')::uuid; g uuid:=(p_input->>'groupId')::uuid;
 sid uuid:=(p_input->>'submissionId')::uuid; cmd text:=p_input->>'action'; rev int:=(p_input->>'expectedRevision')::int;
 v tw_identity.intake_rule_versions%rowtype; r tw_identity.data_submissions%rowtype;
 progress jsonb; prev jsonb; role_name text; msg text; can_request boolean:=false; current_version integer;
 screen text:=p_input->>'screen'; summary text; marker constant text:='68a36f58-301a-4aed-a709-1b85ab82dd30';
begin
 if a is null or o is null or g is null or sid is null or rev is null or cmd is null or cmd not in ('read','save','advance','request','correct')
  or octet_length(p_input::text)>17000 or p_input-array['organizationId','groupId','submissionId','expectedRevision','action','screen','answers','message','documents','requestedFiles']<>'{}'::jsonb then
  raise exception 'Invalid command' using errcode='22023';end if;
 perform tw_identity.require_data_intake();
 if cmd<>'read' then
  if cmd='request' then perform tw_identity.group_directory_lock(o,a);
  else perform 1 from tw_identity.organizations where id=o and status='active' for update;
   if not found or not exists(select 1 from tw_billing_private.annual_term_v1(o)) then raise exception 'Access denied' using errcode='42501';end if;
  end if;
  perform 1 from tw_identity.groups where org_id=o and id=g and status<>'archived' for update;
  if not found then raise exception 'Access denied' using errcode='42501';end if;
  select * into r from tw_identity.data_submissions where org_id=o and group_id=g and id=sid for update;
 else select * into r from tw_identity.data_submissions where org_id=o and group_id=g and id=sid;
 end if;
 if r.applicant_id is null or r.interactive_state is null then raise exception 'Access denied' using errcode='42501';end if;
 progress:=r.interactive_state;
 if r.applicant_id<>a then
  if r.status<>'submitted' or cmd not in ('read','request') then raise exception 'Access denied' using errcode='42501';end if;
  perform tw_identity.data_staff_detail(o,g,sid);
  role_name:=tw_identity.data_staff_role(o,g,a);
  can_request:=coalesce((
  not coalesce((tw_identity.outcome_for_v1(r)->>'independent')::boolean,false)
  or exists(select 1 from tw_identity.group_grants k where k.org_id=o and k.group_id=g
   and k.principal_id not in (a,r.applicant_id)
   and tw_identity.decision_permitted_v1(r,k.principal_id,'approve'))
 ) and role_name in ('Owner','Manager','Processor','Approver') and not (progress ? 'request') and
   exists(select 1 from tw_identity.data_case_workflow where submission_id=sid and state='in_review'),false);
 elsif cmd='request' then raise exception 'Access denied' using errcode='42501';
 end if;
 if rev<>r.revision then raise exception 'Revision changed' using errcode='40001';end if;
 select * into strict v from tw_identity.intake_rule_versions where org_id=o and group_id=g and version=r.rule_version;
 current_version:=case when tw_identity.live_version_v1(o,g,r.rule_version) then r.rule_version else -1 end;
 if cmd in ('save','advance') then
  if r.status<>'draft' or current_version<>r.rule_version or not tw_identity.native_applicant_eligible(o,g) then
   raise exception 'Intake unavailable' using errcode='42501';end if;
  if screen is null or not (progress->'path' ? screen) then raise exception 'Form not reached' using errcode='40001';end if;
  if not exists(select 1 from tw_identity.stage_visits_v1 where child_id=r.id) then perform tw_identity.data_repeat_check(o,g,a,v.repeat_policy);end if;
  progress:=tw_identity.flow_walk_v1(v.interactive_definition,sid,p_input->'answers',screen,cmd='advance');
 elsif cmd='request' then
  if not can_request then raise exception 'Correction unavailable' using errcode='42501';end if;
  msg:=btrim(p_input->>'message');
  if msg is null or length(msg) not between 1 and 1000 or msg !~ '[^[:space:]]' then raise exception 'Reason required' using errcode='22023';end if;
  progress:=progress||jsonb_build_object('request',msg);
  if p_input ? 'requestedFiles' then
   if jsonb_typeof(p_input->'requestedFiles') is distinct from 'array'
    or jsonb_array_length(p_input->'requestedFiles') not between 1 and 100
    or (select count(distinct c.id) from tw_identity.attachment_reservations x
        join tw_identity.committed_attachments c on c.reservation_id=x.id
        join tw_identity.storage_attempts_v2 b on b.applicant_reservation_id=x.id and b.mode='talaworks_managed'
        where x.submission_id=sid and x.applicant_id=r.applicant_id and x.released_at is null and x.cleanup_requested_at is null
         and b.published_at is not null and p_input->'requestedFiles' ? c.id::text)<>jsonb_array_length(p_input->'requestedFiles')
    then raise exception 'Invalid document selection' using errcode='22023';end if;
   progress:=progress||jsonb_build_object('requestedFiles',p_input->'requestedFiles');
  end if;
  can_request:=false;
 elsif cmd='correct' then
  if r.status<>'submitted' or not (progress ? 'request') or not exists(
   select 1 from tw_identity.data_case_workflow where submission_id=sid and state='in_review') then
   raise exception 'No pending correction' using errcode='40001';end if;
  prev:=progress;
  if prev ? 'requestedFiles' and exists(
   select from jsonb_array_elements_text(prev->'requestedFiles') f where not exists(
    select from tw_identity.document_edits_v1 j join tw_identity.attachment_reservations x on x.id=j.old_id
    join tw_identity.attachment_reservations y on y.request_key=j.id and y.submission_id=x.submission_id
    join tw_identity.committed_attachments c on c.reservation_id=y.id
    where j.original=f::uuid and x.submission_id=sid and j.actor_id=a and j.operation='replace' and j.observed_at=x.released_at
    and y.released_at is null and y.cleanup_requested_at is null))
   then raise exception 'Complete requested replacements first' using errcode='23514';end if;
  progress:=tw_identity.flow_walk_v1(v.interactive_definition,sid,p_input->'answers','review',true);
  if progress->'nextForm' is distinct from prev->'nextForm' or progress->'path'<>prev->'path' or progress->'slots'<>prev->'slots' or (not (prev ? 'requestedFiles') and progress->'answers'=prev->'answers') then
   raise exception 'Correct answers on the submitted path' using errcode='22023';end if;
  progress:=progress||jsonb_build_object('history',coalesce(prev->'history','[]')||jsonb_build_array(
   jsonb_build_object('answers',prev->'answers','message',prev->'request','requestedFiles',prev->'requestedFiles','correctedAt',now())));
 end if;
 if cmd<>'read' then
  select string_agg(f->>'title',' → ' order by n) into summary from jsonb_array_elements(v.interactive_definition->'forms') with ordinality x(f,n)
   where progress->'path' ? (f->>'id');
  update tw_identity.data_submissions set interactive_state=progress,
   metadata_values=jsonb_build_object(marker,summary),revision=revision+1,updated_at=now()
   where id=sid returning * into r;
  if cmd in ('request','correct') then
   insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,o,'interactive_'||cmd,sid);
  end if;
 end if;
 if p_input->'documents'='true'::jsonb and (r.applicant_id=a or can_request or progress ? 'request') then
  progress:=progress||jsonb_build_object('documents',coalesce((
   select jsonb_agg(doc order by doc->>'attachmentId') from (
   select jsonb_build_object('attachmentId',c.id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,
    'state',case when x.cleanup_requested_at is not null then 'pending'
     when exists(select from tw_identity.document_edits_v1 e join tw_identity.attachment_reservations y on y.request_key=e.id and y.submission_id=sid
      where e.old_id=x.id and y.released_at is null and e.switched_at is null
       and tw_identity.unclaimed_file_reservation_v3('applicant',y.id,y.object_id)) then 'cancel'
     else 'stored' end) doc
   from tw_identity.attachment_reservations x join tw_identity.committed_attachments c on c.reservation_id=x.id
   join tw_identity.storage_attempts_v2 b on b.applicant_reservation_id=x.id and b.mode='talaworks_managed' and b.published_at is not null
   where x.submission_id=sid and x.applicant_id=r.applicant_id and x.released_at is null
   order by (coalesce(progress->'requestedFiles','[]'::jsonb) ? c.id::text) desc, x.cleanup_requested_at nulls last,c.id limit 100
   ) docs),'[]'::jsonb));
 end if;
 return jsonb_build_object('organizationId',o,'groupId',g,'submissionId',sid,'revision',r.revision,'ruleVersion',r.rule_version,
  'definition',v.interactive_definition,'progress',progress-'history','canRequest',can_request,
  'corrections',coalesce(jsonb_array_length(progress->'history'),0),'superseded',r.status='draft' and current_version<>r.rule_version);
end $function$;

revoke all on function tw_identity.edit_permitted_v1(tw_identity.data_submissions,uuid),
 tw_identity.edit_intent_v1(tw_identity.data_submissions,uuid,uuid),tw_identity.switch_document_v1(uuid,uuid,int,uuid,text),
 tw_identity.document_target_v1(uuid,boolean),tw_identity.document_edit_rpc_v1(text,text),public.tw_document_edit_v1(text,text)
 from public,anon,authenticated,service_role;
grant execute on function tw_identity.document_edit_rpc_v1(text,text),public.tw_document_edit_v1(text,text) to authenticated;
CREATE OR REPLACE FUNCTION tw_identity.case_corrections_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (new.interactive_state ? 'request') is distinct from (old.interactive_state ? 'request') then
  insert into tw_identity.case_messages_v1(org_id,submission_id,author_id,audience,body,request_id)
  values(new.org_id,new.id,tw_identity.actor(),case when new.interactive_state ? 'request' then 'correction' else 'corrected' end,
   coalesce(new.interactive_state->>'request',case when old.interactive_state ? 'requestedFiles' then 'Requested documents replaced and corrections submitted.' else 'Corrected answers submitted.' end),gen_random_uuid());
 end if;
 return new;
end $function$;
notify pgrst, 'reload schema';
