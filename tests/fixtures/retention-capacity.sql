-- Minimal isolated schema for the signed database cleanup and pooled quota path.
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE SCHEMA tw_identity;
CREATE SCHEMA tw_billing_private;
CREATE SCHEMA tw_attachment_http_private;
CREATE SCHEMA extensions;
CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
SET search_path=tw_identity, public;

CREATE TABLE organizations(id uuid,status text);
CREATE TABLE groups(org_id uuid,id uuid);
CREATE TABLE data_submissions(id uuid,org_id uuid,group_id uuid,applicant_id uuid,status text,updated_at timestamptz,revision int);
CREATE TABLE data_case_workflow(submission_id uuid,decision text,closed_at timestamptz);
CREATE TABLE file_links_v1(submission_id uuid,reservation_id uuid,detached_at timestamptz);
CREATE TABLE rejected_retention_v1(org_id uuid,group_id uuid,days int,enabled_at timestamptz,changed_by uuid);
CREATE TABLE attachment_reservations(id uuid,org_id uuid,group_id uuid,submission_id uuid,applicant_id uuid,
 destination_id uuid,object_id uuid,expected_bytes bigint,expected_mime text,expected_sha256 text,
 released_at timestamptz,release_reason text,cleanup_requested_at timestamptz,cleanup_key uuid,multipart_cleanup_session_id uuid);
CREATE TABLE storage_attempts_v2(attempt_id uuid,applicant_reservation_id uuid,actor_id uuid,submission_id uuid,
 destination_id uuid,object_id uuid,expected_bytes bigint,expected_mime text,expected_sha256 text,mode text,
 fingerprint text,transfer_kind text,phase text,generation text,published_at timestamptz,publication_receipt jsonb,
 cleaned_at timestamptz,recovery_frozen_at timestamptz,part_count int,output_reservation_id uuid);
CREATE TABLE attachment_transfer_attempts(reservation_id uuid,attempt_id uuid,state text,generation text);
CREATE TABLE committed_attachments(id uuid,reservation_id uuid);
CREATE TABLE multipart_upload_sessions(object_id uuid,applicant_reservation_id uuid);
CREATE TABLE storage_dispatch_v2(attempt_id uuid,state text,result_digest text);
CREATE TABLE document_edits_v1(id uuid default gen_random_uuid(),old_id uuid,original uuid,actor_id uuid,
 revision int,operation text,retention boolean,switched_at timestamptz,last_claimed_at timestamptz,observed_at timestamptz,evidence text);
CREATE TABLE audit(actor_id uuid,org_id uuid,event text,target_id uuid);
CREATE TABLE organization_database_quota_v1(org_id uuid,additional_gb int,enforcement_enabled boolean,policy_mode text);
CREATE TABLE attachment_destinations(id uuid,org_id uuid,group_id uuid,mode text,quota_bytes bigint);
CREATE TABLE approval_output_reservations(destination_id uuid,expected_bytes bigint,released_at timestamptz);
CREATE TABLE storage_destination_budget_v2(destination_id uuid,max_held_bytes bigint);
CREATE TABLE storage_attempt_budget_v2(singleton boolean,max_held_bytes bigint);
CREATE TABLE group_pool_v1(destination_id uuid,org_id uuid,group_id uuid);
CREATE TABLE managed_destination_bindings(destination_id uuid,provider text,fingerprint text);
CREATE TABLE tw_attachment_http_private.owner_file_key_v1(singleton boolean,material bytea);
CREATE TABLE tw_attachment_http_private.owner_file_nonce_v1(nonce uuid primary key,expires bigint);
CREATE TABLE tw_attachment_http_private.managed_bucket_v1(singleton boolean,bucket_name text,account_id text,bucket_id text);
CREATE TABLE tw_attachment_http_private.owner_files_v1(org_id uuid,state text,bytes bigint);

-- External gates and billing use local stand-ins. No provider access.
CREATE FUNCTION require_attachment_planning() RETURNS void LANGUAGE sql AS $$ SELECT NULL::void $$;
CREATE FUNCTION storage_lock_budget_v2() RETURNS void LANGUAGE plpgsql SET search_path='' AS $$
begin
 perform 1 from tw_identity.storage_attempt_budget_v2 where singleton for update;
 if not found then raise exception 'Storage admission unavailable' using errcode='42501';end if;
end $$;
CREATE FUNCTION physical_binding_matches(uuid,text,text) RETURNS boolean LANGUAGE sql AS $$ SELECT $3='bound' $$;
CREATE FUNCTION removal_reservation_finalization_allowed_v3(uuid,jsonb,jsonb) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE FUNCTION tw_billing_private.paid_managed_bytes_v3(uuid,int) RETURNS bigint LANGUAGE sql AS $$ SELECT $2::bigint $$;

-- Baseline pool and release functions from the deployment preceding this migration.
CREATE OR REPLACE FUNCTION tw_identity.destination_charged_bytes(p_destination uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce((select sum(expected_bytes) from tw_identity.attachment_reservations where destination_id=p_destination and released_at is null),0)
 + coalesce((select sum(expected_bytes) from tw_identity.approval_output_reservations where destination_id=p_destination and released_at is null),0)
$function$;
CREATE OR REPLACE FUNCTION tw_identity.pool_remaining_v1(o uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select tw_billing_private.paid_managed_bytes_v3(o,q.additional_gb)
 - (select coalesce(sum(quota_bytes),0) from tw_identity.attachment_destinations where org_id=o and mode='talaworks_managed')
 - (select coalesce(sum(bytes),0) from tw_attachment_http_private.owner_files_v1 where org_id=o and state<>'removed')
 from tw_identity.organization_database_quota_v1 q where q.org_id=o and q.enforcement_enabled and q.policy_mode='files'
$function$;
CREATE OR REPLACE FUNCTION tw_identity.size_group_v1(dst uuid, amount bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d tw_identity.attachment_destinations%rowtype; available numeric;
begin
 select * into strict d from tw_identity.attachment_destinations where id=dst and mode='talaworks_managed' for update;
 perform 1 from tw_identity.organization_database_quota_v1 where org_id=d.org_id for update;
 available:=tw_identity.pool_remaining_v1(d.org_id);
 if amount is null or amount<1 or amount<tw_identity.destination_charged_bytes(dst) or
   (amount>d.quota_bytes and (available is null or amount-d.quota_bytes>available))
 then raise exception 'Insufficient storage' using errcode='23514';end if;
 if amount<>d.quota_bytes then
  update tw_identity.attachment_destinations set quota_bytes=amount where id=dst;
  update tw_identity.storage_destination_budget_v2 set max_held_bytes=least(amount,
    (select max_held_bytes from tw_identity.storage_attempt_budget_v2 where singleton)) where destination_id=dst;
  if not found then raise exception 'Storage budget missing' using errcode='23514';end if;
 end if;
end $function$;
CREATE OR REPLACE FUNCTION tw_identity.return_pool_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if exists(select from tw_identity.group_pool_v1 where destination_id=new.destination_id) then
  perform 1 from tw_identity.attachment_destinations where id=new.destination_id for update;
  perform tw_identity.size_group_v1(new.destination_id,greatest(1,tw_identity.destination_charged_bytes(new.destination_id)::bigint));
 end if;
 return null;
end $function$;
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
CREATE TRIGGER return_pool_v1 AFTER UPDATE OF released_at ON attachment_reservations
 FOR EACH ROW WHEN (old.released_at IS NULL AND new.released_at IS NOT NULL) EXECUTE FUNCTION return_pool_v1();
CREATE TRIGGER return_pool_v1 AFTER UPDATE OF released_at ON approval_output_reservations
 FOR EACH ROW WHEN (old.released_at IS NULL AND new.released_at IS NOT NULL) EXECUTE FUNCTION return_pool_v1();
CREATE TRIGGER retain_charge BEFORE UPDATE OF released_at ON attachment_reservations
 FOR EACH ROW EXECUTE FUNCTION storage_retain_attempt_charge_v2();
