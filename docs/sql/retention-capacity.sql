-- Apply atomically after rejected-file reuse, managed pools and standalone attachment volumes.
-- No policy, job, destination or reservation is changed by this migration.
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $guard$
BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.tw_rejected_cleanup_v1(text,text)'::regprocedure)
    IS DISTINCT FROM '9239c10f6bc3a5aed8004997a52c9d05'
 OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='tw_attachment_http_private.check_owner_space_v1()'::regprocedure)
    IS DISTINCT FROM '77e93bf5bd10ddb6bc4df0f955ede55f'
 THEN RAISE EXCEPTION 'Review retention and owner quota definitions before upgrading'; END IF;
END $guard$;

-- Prefilter both queues. The locked document target and signed observation remain mandatory.
CREATE FUNCTION tw_identity.retention_target_ready_v1(res uuid) RETURNS boolean
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $ready$
 SELECT EXISTS (
  SELECT FROM tw_identity.attachment_reservations r
  JOIN tw_identity.organizations o ON o.id=r.org_id AND o.status='active'
  JOIN tw_identity.data_submissions s ON s.id=r.submission_id AND s.org_id=r.org_id
   AND s.group_id=r.group_id AND s.applicant_id=r.applicant_id AND s.status='submitted'
  JOIN tw_identity.data_case_workflow w ON w.submission_id=s.id AND w.decision='rejected'
  JOIN tw_identity.attachment_destinations d ON d.id=r.destination_id AND d.org_id=r.org_id
   AND d.group_id=r.group_id AND d.mode='talaworks_managed'
  JOIN tw_identity.storage_attempts_v2 a ON a.applicant_reservation_id=r.id AND a.actor_id=r.applicant_id
   AND a.submission_id=s.id AND a.destination_id=d.id AND a.mode=d.mode AND a.object_id=r.object_id
   AND a.transfer_kind='single' AND a.phase='stored' AND a.published_at IS NOT NULL
   AND a.generation IS NOT NULL AND a.cleaned_at IS NULL AND a.recovery_frozen_at IS NULL
  JOIN tw_identity.managed_destination_bindings b ON b.destination_id=d.id
   AND b.provider='b2_native_v4' AND b.fingerprint=a.fingerprint
  JOIN tw_identity.attachment_transfer_attempts t ON t.reservation_id=r.id AND t.attempt_id=a.attempt_id
   AND t.state='committed' AND t.generation=a.generation
  JOIN tw_identity.committed_attachments c ON c.reservation_id=r.id
   AND c.id::text=a.publication_receipt->>'attachmentId'
  WHERE r.id=res AND r.released_at IS NULL AND r.multipart_cleanup_session_id IS NULL
   AND (a.expected_bytes,a.expected_sha256,a.expected_mime)=(r.expected_bytes,r.expected_sha256,r.expected_mime)
   AND NOT EXISTS (SELECT FROM tw_identity.multipart_upload_sessions m
                   WHERE m.object_id=r.object_id OR m.applicant_reservation_id=r.id)
   AND (SELECT count(*)=1 AND count(*) FILTER (WHERE state='acknowledged' AND result_digest IS NOT NULL)=1
        FROM tw_identity.storage_dispatch_v2 WHERE attempt_id=a.attempt_id)
   AND tw_identity.file_last_unused_v1(r.id)<>'infinity'
 )
$ready$;
REVOKE ALL ON FUNCTION tw_identity.retention_target_ready_v1(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.tw_rejected_cleanup_v1(p_body text, p_mac text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 req jsonb; cmd text; res uuid; stamp timestamptz;
 s tw_identity.data_submissions%rowtype; x tw_identity.attachment_reservations%rowtype;
 a tw_identity.storage_attempts_v2%rowtype; j tw_identity.document_edits_v1%rowtype;
 ts bigint:=floor(extract(epoch from clock_timestamp())); k bytea; mac bytea; supplied bytea; diff integer:=0;
 bucket jsonb; target jsonb; digest text; pending boolean;
begin
 if p_body is null or octet_length(p_body)>4096 or p_mac is null or p_mac!~'^[0-9a-f]{64}$'
 then raise exception 'Access denied' using errcode='42501';end if;
 select material into strict k from tw_attachment_http_private.owner_file_key_v1 where singleton;
 mac:=extensions.hmac(convert_to('rejected-retention-v1'||chr(10)||p_body,'UTF8'),k,'sha256');
 supplied:=decode(p_mac,'hex');
 for i in 0..31 loop diff:=diff | (get_byte(mac,i) # get_byte(supplied,i));end loop;
 if diff<>0 then raise exception 'Access denied' using errcode='42501';end if;
 req:=p_body::jsonb; cmd:=req->>'action';
 if cmd is null or cmd not in ('claim','finish') or (req->>'expires')::bigint is null
 or (req->>'expires')::bigint not between ts and ts+60
 then raise exception 'Access denied' using errcode='42501';end if;
 delete from tw_attachment_http_private.owner_file_nonce_v1 where expires<ts;
 insert into tw_attachment_http_private.owner_file_nonce_v1 values ((req->>'nonce')::uuid,(req->>'expires')::bigint);
 if cmd='claim' then
  if not exists(select from tw_identity.rejected_retention_v1)
   and not exists(select from tw_identity.document_edits_v1 where retention and observed_at is null)
  then return jsonb_build_object('status','idle');end if;
  select e.old_id into res from tw_identity.document_edits_v1 e
   join tw_identity.attachment_reservations r on r.id=e.old_id and r.cleanup_key=e.id
   where e.retention and e.observed_at is null and e.last_claimed_at<now()-interval '15 minutes'
    and e.switched_at is not null and r.cleanup_requested_at is not null
    and tw_identity.retention_target_ready_v1(r.id)
   order by e.last_claimed_at limit 1;
  pending:=found;
  if not pending then
   select r.id into res from tw_identity.rejected_retention_v1 p
    join tw_identity.attachment_reservations r on r.org_id=p.org_id and r.group_id=p.group_id
    where r.cleanup_requested_at is null and r.released_at is null and tw_identity.retention_due_v1(r.id)
     and tw_identity.retention_target_ready_v1(r.id)
    order by random() limit 1;
  end if;
  if res is null then return jsonb_build_object('status','idle');end if;
 else
  pending:=true;
  select old_id into strict res from tw_identity.document_edits_v1 where id=(req->>'job')::uuid and retention and observed_at is null;
 end if;
 perform tw_identity.require_attachment_planning();
 a:=tw_identity.document_target_v1(res,pending);
 select * into strict x from tw_identity.attachment_reservations where id=res;
 select * into strict s from tw_identity.data_submissions where id=x.submission_id and applicant_id=x.applicant_id
  and status='submitted' and exists(select from tw_identity.data_case_workflow where submission_id=x.submission_id and decision='rejected');
 if a.mode is distinct from 'talaworks_managed' or a.transfer_kind is distinct from 'single'
  or x.multipart_cleanup_session_id is not null or not tw_identity.retention_target_ready_v1(res)
 then raise exception 'Ineligible file' using errcode='40001';end if;
 if pending then
  select * into strict j from tw_identity.document_edits_v1 where id=x.cleanup_key and old_id=res and retention
   and observed_at is null and switched_at is not null for update;
  if cmd='claim' then
   if j.last_claimed_at>=now()-interval '15 minutes' then return jsonb_build_object('status','idle');end if;
   update tw_identity.document_edits_v1 set last_claimed_at=clock_timestamp() where id=j.id;
  end if;
 else
  if not tw_identity.retention_due_v1(res) then return jsonb_build_object('status','idle');end if;
  insert into tw_identity.document_edits_v1(old_id,original,actor_id,revision,operation,retention,switched_at,last_claimed_at)
   select res,c.id,s.applicant_id,s.revision,'remove',true,now(),now() from tw_identity.committed_attachments c
   where c.reservation_id=res returning * into strict j;
  update tw_identity.attachment_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=j.id where id=res;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) select changed_by,s.org_id,'rejected_cleanup_started',s.id
    from tw_identity.rejected_retention_v1 where org_id=s.org_id and group_id=s.group_id;
 end if;
 select jsonb_build_object('accountId',account_id,'bucketId',bucket_id) into strict bucket
  from tw_attachment_http_private.managed_bucket_v1 where singleton and bucket_name='talaworks-production';
 target:=bucket||jsonb_build_object('job',j.id,'reservationId',x.id,'organizationId',s.org_id,'destinationId',a.destination_id,'objectId',a.object_id,'generation',a.generation);
 digest:=encode(sha256(convert_to(target::text,'UTF8')),'hex');
 if cmd<>'finish' then return target||jsonb_build_object('status','pending','digest',digest);end if;
 if (req->>'job')::uuid is distinct from j.id or req->>'digest' is distinct from digest then raise exception 'Observation conflict' using errcode='40001';end if;
 stamp:=clock_timestamp();
 update tw_identity.document_edits_v1 set observed_at=stamp,evidence=digest where id=j.id;
 update tw_identity.storage_attempts_v2 set recovery_frozen_at=stamp,cleaned_at=stamp
  where attempt_id=a.attempt_id and cleaned_at is null and recovery_frozen_at is null;
 if not found then raise exception 'Observation conflict' using errcode='40001';end if;
 update tw_identity.attachment_reservations set released_at=stamp,release_reason='verified_absent'
  where id=x.id and released_at is null and cleanup_key=j.id;
 if not found then raise exception 'Release conflict' using errcode='40001';end if;
 update tw_identity.data_submissions set revision=revision+1,updated_at=stamp where id=s.id or
  (status='submitted' and id in (select l.submission_id from tw_identity.file_links_v1 l where l.reservation_id=res and l.detached_at is null));
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(s.applicant_id,s.org_id,'rejected_cleanup_completed',s.id);
 return jsonb_build_object('status','released');
end $function$;

CREATE OR REPLACE FUNCTION tw_attachment_http_private.check_owner_space_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE capacity bigint;
BEGIN
 IF NEW.mode<>'talaworks_managed' THEN RETURN NEW; END IF;
 SELECT tw_billing_private.paid_managed_bytes_v3(NEW.org_id,q.additional_gb) INTO capacity
 FROM tw_identity.organization_database_quota_v1 q WHERE org_id=NEW.org_id FOR UPDATE;
 -- Return only surplus from the same pool after locking the organization.
 -- A reduced or unavailable allowance must not trap a verified release.
 IF TG_OP='UPDATE' AND OLD.mode='talaworks_managed'
  AND NEW.quota_bytes<OLD.quota_bytes
  AND (to_jsonb(NEW)-'quota_bytes')=(to_jsonb(OLD)-'quota_bytes')
  AND EXISTS(SELECT FROM tw_identity.group_pool_v1 p WHERE p.destination_id=OLD.id
    AND p.org_id=OLD.org_id AND p.group_id=OLD.group_id)
  AND NEW.quota_bytes=greatest(1,tw_identity.destination_charged_bytes(OLD.id))
 THEN RETURN NEW; END IF;
 IF EXISTS(SELECT FROM tw_attachment_http_private.owner_files_v1 WHERE org_id=NEW.org_id AND state<>'removed')
 AND (capacity IS NULL OR
  (SELECT sum(bytes) FROM tw_attachment_http_private.owner_files_v1 WHERE org_id=NEW.org_id AND state<>'removed')+
  (SELECT coalesce(sum(quota_bytes),0) FROM tw_identity.attachment_destinations
    WHERE org_id=NEW.org_id AND mode='talaworks_managed' AND id<>NEW.id)+NEW.quota_bytes>capacity)
 THEN RAISE EXCEPTION 'Storage allocated' USING errcode='23514'; END IF;
 RETURN NEW;
END $function$;
