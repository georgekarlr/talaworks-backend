-- 13D21C: closed payment fulfillment transport and real-user inspection.
-- No new merchant credentials, public grant, approved job or provider action.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
LOCK TABLE tw_identity.data_intake_gate,tw_attachment_http_private.user_storage_proof_key IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.user_storage_proof_key)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Inactive integration required';END IF;
END $guard$;
CREATE TABLE tw_billing_private.payment_ingress_key_v4(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 merchant_reference text NOT NULL CHECK(merchant_reference~'^[A-Za-z0-9._:-]{1,160}$'),
 key_material bytea NOT NULL CHECK(octet_length(key_material)=32 AND key_material<>decode(repeat('00',32),'hex'))
);
ALTER TABLE tw_billing_private.payment_ingress_key_v4 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_private.payment_ingress_key_v4 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE OR REPLACE FUNCTION tw_billing_private.apply_confirmed_payment_v4(p_invoice uuid, p_merchant_ref text, p_payment_id text, p_checkout_id text, p_event_id text, p_paid_minor bigint, p_currency text, p_paid_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE i tw_billing_private.organization_invoices%rowtype;r tw_billing_private.organization_payment_receipts%rowtype;prior_end timestamptz;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice;
 PERFORM 1 FROM tw_identity.organizations WHERE id=i.org_id FOR UPDATE;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=i.org_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT i FROM tw_billing_private.organization_invoices WHERE invoice_id=p_invoice FOR UPDATE;
 IF p_merchant_ref IS DISTINCT FROM i.merchant_reference OR p_paid_minor IS DISTINCT FROM i.payable_minor OR p_currency IS DISTINCT FROM i.payable_currency OR p_paid_at IS NULL OR p_paid_at<i.created_at OR p_paid_at>clock_timestamp() THEN RAISE EXCEPTION 'Payment evidence mismatch' USING errcode='22023';END IF;
 SELECT * INTO r FROM tw_billing_private.organization_payment_receipts WHERE invoice_id=p_invoice;
 IF FOUND THEN
  IF (r.merchant_reference,r.provider_payment_id,r.provider_checkout_id,r.provider_event_id,r.paid_minor,r.currency,r.paid_at) IS DISTINCT FROM (p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at) THEN RAISE EXCEPTION 'Payment receipt conflict' USING errcode='40001';END IF;
  RETURN p_invoice;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_billing_private.organization_checkout_binding c WHERE c.invoice_id=p_invoice AND c.merchant_reference=p_merchant_ref AND c.checkout_id=p_checkout_id) THEN RAISE EXCEPTION 'Unbound checkout' USING errcode='42501';END IF;
 -- Current-term fulfillment only. Future/expired terms need explicit
 -- reconciliation; a late event cannot overwrite a newer entitlement.
 IF i.period_start>clock_timestamp() OR i.period_end<=clock_timestamp() THEN RAISE EXCEPTION 'Payment term needs reconciliation' USING errcode='40001';END IF;
 SELECT old.period_end INTO prior_end FROM tw_billing_private.organization_entitlement e JOIN tw_billing_private.organization_invoices old ON old.invoice_id=e.invoice_id WHERE e.org_id=i.org_id;
 IF prior_end IS NOT NULL AND prior_end>i.period_start THEN RAISE EXCEPTION 'Entitlement term conflict' USING errcode='40001';END IF;
 INSERT INTO tw_billing_private.organization_payment_receipts(invoice_id,provider,merchant_reference,provider_payment_id,provider_checkout_id,provider_event_id,paid_minor,currency,paid_at)
 VALUES(p_invoice,'paymongo',p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at);
 INSERT INTO tw_billing_private.organization_entitlement(org_id,invoice_id) VALUES(i.org_id,p_invoice)
 ON CONFLICT(org_id) DO UPDATE SET invoice_id=excluded.invoice_id;
 -- Set the exact purchased amount, never add it repeatedly. Do not enable
 -- hard enforcement, file capacity, billing status or deletion here.
 UPDATE tw_identity.organization_database_quota_v1 SET additional_gb=i.additional_database_gb WHERE org_id=i.org_id;
 RETURN p_invoice;
END $function$
;
REVOKE ALL ON FUNCTION tw_billing_private.apply_confirmed_payment_v4(uuid,text,text,text,text,bigint,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE OR REPLACE FUNCTION tw_billing_private.post_confirmed_organization_payment(p_invoice uuid,p_merchant_ref text,p_payment_id text,p_checkout_id text,p_event_id text,p_paid_minor bigint,p_currency text,p_paid_at timestamptz)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $admin$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 RETURN tw_billing_private.apply_confirmed_payment_v4(p_invoice,p_merchant_ref,p_payment_id,p_checkout_id,p_event_id,p_paid_minor,p_currency,p_paid_at);
END $admin$;
-- Fixed, closed ingress. Worker verifies original provider HMAC and sends
-- only the signed redacted projection, not the original webhook payload.
-- Dedicated ingress key is independent of storage/auth/provider keys.
CREATE FUNCTION public.tw_payment_confirmed_event_v4(p_envelope text,p_signature text)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $pay$
DECLARE k tw_billing_private.payment_ingress_key_v4%rowtype;e jsonb;mac bytea;provided bytea;diff integer:=0;n integer;now_s bigint;invoice uuid;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'anon'
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND 4096
 OR p_signature IS NULL OR p_signature!~'^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'Payment ingress denied' USING errcode='42501';END IF;
 SELECT * INTO STRICT k FROM tw_billing_private.payment_ingress_key_v4 WHERE singleton;
 mac:=extensions.hmac(convert_to('talaworks-payment-ingress-v4'||chr(10)||p_envelope,'UTF8'),k.key_material,'sha256');
 provided:=decode(p_signature,'hex');
 FOR n IN 0..31 LOOP diff:=diff|(get_byte(mac,n)#get_byte(provided,n));END LOOP;
 IF diff<>0 THEN RAISE EXCEPTION 'Payment ingress denied' USING errcode='42501';END IF;
 e:=p_envelope::jsonb;
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Payment ingress denied' USING errcode='42501';END IF;
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(e) x) IS DISTINCT FROM 'checkoutId,currency,eventId,expiresAt,invoiceId,live,merchantReference,paidAt,paidMinor,paymentId,version'
 OR e->'version' IS DISTINCT FROM '4'::jsonb OR e->'live' IS DISTINCT FROM 'true'::jsonb
 OR e->>'merchantReference' IS DISTINCT FROM k.merchant_reference OR e->>'currency' IS DISTINCT FROM 'PHP'
 OR coalesce(e->>'invoiceId','')!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR coalesce(e->>'checkoutId','')!~'^cs_[A-Za-z0-9_-]{1,150}$'
 OR coalesce(e->>'paymentId','')!~'^pay_[A-Za-z0-9_-]{1,150}$'
 OR coalesce(e->>'eventId','')!~'^evt_[A-Za-z0-9_-]{1,150}$'
 OR jsonb_typeof(e->'paidMinor') IS DISTINCT FROM 'number' OR coalesce(e->>'paidMinor','')!~'^[1-9][0-9]{0,15}$'
 OR jsonb_typeof(e->'expiresAt') IS DISTINCT FROM 'number' OR coalesce(e->>'expiresAt','')!~'^[1-9][0-9]{0,11}$'
 OR coalesce(e->>'paidAt','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.]000Z$'
 THEN RAISE EXCEPTION 'Payment ingress denied' USING errcode='42501';END IF;
 now_s:=floor(extract(epoch from clock_timestamp()))::bigint;
 IF (e->>'expiresAt')::bigint<=now_s OR (e->>'expiresAt')::bigint>now_s+60 OR (e->>'paidMinor')::bigint>9007199254740991 THEN RAISE EXCEPTION 'Payment ingress expired or invalid' USING errcode='42501';END IF;
 invoice:=(e->>'invoiceId')::uuid;
 -- Exact durable checkout and receipt identities are the idempotency
 -- authority; replay within the short signed window grants nothing twice.
 RETURN tw_billing_private.apply_confirmed_payment_v4(invoice,k.merchant_reference,e->>'paymentId',e->>'checkoutId',e->>'eventId',(e->>'paidMinor')::bigint,'PHP',(e->>'paidAt')::timestamptz);
END $pay$;
REVOKE ALL ON FUNCTION public.tw_payment_confirmed_event_v4(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE OR REPLACE FUNCTION tw_attachment_http_private.authorize_user_storage_call(p_expected_operation text, p_envelope text, p_signature text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 key_bytes bytea; expected_mac bytea; supplied_mac bytea; delta integer:=0; i integer;
 e jsonb; actor_id uuid; session_id text; proof_nonce uuid; expires bigint; ts bigint;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'iss' IS DISTINCT FROM 'https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
 OR auth.jwt()->'aud' IS DISTINCT FROM '"authenticated"'::jsonb
 OR auth.jwt()->'is_anonymous' IS DISTINCT FROM 'false'::jsonb
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['tw_attachment_http_recovery_open_user','tw_attachment_http_recovery_observe_user','tw_attachment_http_resolve_scope','tw_attachment_http_reserve','tw_attachment_http_read_target','tw_attachment_http_file_control','tw_attachment_http_file_open','tw_attachment_http_file_form','tw_attachment_http_file_create','tw_attachment_http_file_command','tw_attachment_http_output_reserve','tw_attachment_http_released_output_page','tw_attachment_http_released_output_target','tw_attachment_http_staff_output_page','tw_attachment_http_staff_output_command','tw_attachment_http_v2_claim','tw_attachment_http_v2_spend','tw_attachment_http_v2_observe_single','tw_attachment_http_v2_unknown_single','tw_attachment_http_v2_publish_single','tw_attachment_http_v2_receipt','tw_attachment_http_v2_multipart_discover','tw_attachment_http_v2_multipart_work','tw_attachment_http_v2_multipart_spend','tw_attachment_http_v2_multipart_observe','tw_attachment_http_v2_multipart_unknown','tw_attachment_http_v2_multipart_publish'])
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND 16384
 OR p_signature IS NULL OR p_signature!~'^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 actor_id:=tw_identity.actor();
 session_id:=auth.jwt()->>'session_id';
 IF session_id IS NULL OR session_id!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.principals p WHERE p.id=actor_id AND p.state='active')
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry r WHERE r.subject=actor_id)
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 SELECT k.key_material INTO key_bytes FROM tw_attachment_http_private.user_storage_proof_key k WHERE singleton;
 IF key_bytes IS NULL THEN RAISE EXCEPTION 'Storage authorization unavailable' USING errcode='42501';END IF;
 expected_mac:=extensions.hmac(convert_to('talaworks-storage-proof-v1'||chr(10)||p_envelope,'UTF8'),key_bytes,'sha256');
 supplied_mac:=decode(p_signature,'hex');
 FOR i IN 0..31 LOOP
  delta:=delta | (get_byte(expected_mac,i) # get_byte(supplied_mac,i));
 END LOOP;
 IF delta<>0 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 e:=p_envelope::jsonb;
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e) k) IS DISTINCT FROM 'actorId,expiresAt,nonce,operation,payload,sessionId,version'
 OR e->'version' IS DISTINCT FROM '1'::jsonb
 OR e->'actorId' IS DISTINCT FROM to_jsonb(actor_id::text)
 OR e->'sessionId' IS DISTINCT FROM to_jsonb(session_id)
 OR e->'operation' IS DISTINCT FROM to_jsonb(p_expected_operation)
 OR jsonb_typeof(e->'payload') IS DISTINCT FROM 'object'
 OR (e->'payload') ?| ARRAY['p_actor','p_session']
 OR jsonb_typeof(e->'nonce') IS DISTINCT FROM 'string'
 OR e->>'nonce'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR jsonb_typeof(e->'expiresAt') IS DISTINCT FROM 'number'
 OR e->>'expiresAt'!~'^[1-9][0-9]{0,11}$'
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 expires:=(e->>'expiresAt')::bigint; proof_nonce:=(e->>'nonce')::uuid;
 IF expires<=ts OR expires>ts+60 THEN RAISE EXCEPTION 'Storage authorization expired' USING errcode='42501';END IF;
 -- Bounded removal of expired nonces only; no file/attempt/quota release.
 DELETE FROM tw_attachment_http_private.user_storage_proof_nonce n
 WHERE n.nonce IN (SELECT x.nonce FROM tw_attachment_http_private.user_storage_proof_nonce x
 WHERE x.expires_at<=ts ORDER BY x.expires_at,x.nonce LIMIT 64 FOR UPDATE SKIP LOCKED);
 INSERT INTO tw_attachment_http_private.user_storage_proof_nonce(nonce,expires_at) VALUES(proof_nonce,expires) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'Storage authorization replay denied' USING errcode='42501';END IF;
 RETURN e;
END $function$
;
-- The real user must be the pre-approved operator and retain a live
-- session and group role. The approver must still be an active org owner.
-- No impersonation or rewriting of JWT claims. No automatic job creation.
CREATE FUNCTION tw_attachment_http_private.user_inspection_job_v4(p_job uuid,p_assertion uuid,p_open boolean)
RETURNS tw_identity.storage_recovery_jobs_v2 LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $job$
DECLARE j tw_identity.storage_recovery_jobs_v2%rowtype;a tw_identity.storage_attempts_v2%rowtype;s tw_identity.data_submissions%rowtype;who uuid:=tw_identity.actor();
BEGIN
 IF current_user<>'postgres' OR session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated' OR p_assertion IS NULL OR p_open IS NULL THEN RAISE EXCEPTION 'Inspection denied' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.storage_recovery_jobs_v2 WHERE job_id=p_job FOR UPDATE;
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id FOR UPDATE;
 SELECT * INTO STRICT s FROM tw_identity.data_submissions WHERE id=a.submission_id;
 IF j.operator_id IS DISTINCT FROM who OR j.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id'
 OR j.approved_by=who OR j.completed_at IS NOT NULL OR j.expires_at<=clock_timestamp()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id JOIN tw_identity.principals p ON p.id=o.owner_id WHERE o.id=s.org_id AND o.status='active' AND o.owner_id=j.approved_by AND m.status='active' AND p.state='active')
 OR coalesce(tw_identity.data_staff_role(s.org_id,s.group_id,who) IN ('Owner','Manager'),false) IS NOT TRUE
 OR (j.destination_id,j.fingerprint) IS DISTINCT FROM (a.destination_id,a.fingerprint)
 OR tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) IS DISTINCT FROM true
 OR a.published_at IS NOT NULL OR a.cleaned_at IS NOT NULL OR a.generation IS NOT NULL
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2 d WHERE d.operation_id=j.operation_id AND d.attempt_id=a.attempt_id AND d.state IN ('spent','unknown'))
 OR (p_open AND (j.opened_at IS NOT NULL OR a.recovery_frozen_at IS NOT NULL))
 OR (NOT p_open AND (j.opened_at IS NULL OR j.assertion_id IS DISTINCT FROM p_assertion OR a.recovery_frozen_at IS NULL))
 THEN RAISE EXCEPTION 'Inspection scope denied' USING errcode='42501';END IF;
 RETURN j;
END $job$;
CREATE FUNCTION public.tw_user_recovery_open_v4(p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $open$
DECLARE e jsonb;j tw_identity.storage_recovery_jobs_v2%rowtype;a tw_identity.storage_attempts_v2%rowtype;d tw_identity.storage_dispatch_v2%rowtype;assertion uuid;
BEGIN
 e:=tw_attachment_http_private.authorize_user_storage_call('tw_attachment_http_recovery_open_user',p_envelope,p_signature);
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(e->'payload') x) IS DISTINCT FROM 'p_assertion,p_job' THEN RAISE EXCEPTION 'Inspection scope denied' USING errcode='42501';END IF;
 assertion:=(e->'payload'->>'p_assertion')::uuid;
 j:=tw_attachment_http_private.user_inspection_job_v4((e->'payload'->>'p_job')::uuid,assertion,true);
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id;
 SELECT * INTO STRICT d FROM tw_identity.storage_dispatch_v2 WHERE operation_id=j.operation_id AND attempt_id=a.attempt_id AND state IN ('spent','unknown');
 UPDATE tw_identity.storage_attempts_v2 SET recovery_frozen_at=clock_timestamp() WHERE attempt_id=a.attempt_id AND recovery_frozen_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Inspection freeze denied';END IF;
 UPDATE tw_identity.storage_recovery_jobs_v2 SET assertion_id=assertion,opened_at=clock_timestamp() WHERE job_id=j.job_id AND opened_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Inspection open denied';END IF;
 RETURN jsonb_build_object('jobId',j.job_id,'attemptId',a.attempt_id,'action','inspect','reservationId',coalesce(a.applicant_reservation_id,a.output_reservation_id),'objectId',a.object_id,'destinationId',a.destination_id,'fingerprint',a.fingerprint,'mode',a.mode,'kind',a.transfer_kind,'bytes',a.expected_bytes,'sha256',a.expected_sha256,'expiresAt',floor(extract(epoch from a.expires_at)*1000)::bigint,'jobExpiresAt',floor(extract(epoch from j.expires_at)*1000)::bigint,'partBytes',a.part_bytes,'partCount',a.part_count,'providerId',a.provider_session,'generation',a.generation,'cleanupKey',NULL,'operation',jsonb_build_object('operationId',d.operation_id,'intentDigest',d.intent_digest,'action',d.action,'partNumber',d.part_number,'partLength',d.part_length,'partSha1',d.part_sha1,'partSha256',d.part_sha256));
END $open$;
CREATE FUNCTION public.tw_user_recovery_observe_v4(p_envelope text,p_signature text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $observe$
DECLARE e jsonb;v jsonb;j tw_identity.storage_recovery_jobs_v2%rowtype;a tw_identity.storage_attempts_v2%rowtype;d tw_identity.storage_dispatch_v2%rowtype;provider text;digest text;
BEGIN
 e:=tw_attachment_http_private.authorize_user_storage_call('tw_attachment_http_recovery_observe_user',p_envelope,p_signature);v:=e->'payload';
 IF (SELECT string_agg(x,',' ORDER BY x COLLATE "C") FROM jsonb_object_keys(v) x) IS DISTINCT FROM 'p_assertion,p_digest,p_intent,p_job,p_operation,p_provider' THEN RAISE EXCEPTION 'Inspection scope denied' USING errcode='42501';END IF;
 j:=tw_attachment_http_private.user_inspection_job_v4((v->>'p_job')::uuid,(v->>'p_assertion')::uuid,false);
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id;
 SELECT * INTO STRICT d FROM tw_identity.storage_dispatch_v2 WHERE operation_id=j.operation_id AND attempt_id=a.attempt_id AND state IN ('spent','unknown');
 provider:=v->>'p_provider';digest:=v->>'p_digest';
 IF v->>'p_operation' IS DISTINCT FROM d.operation_id::text OR v->>'p_intent' IS DISTINCT FROM d.intent_digest
 OR provider IS NULL OR provider!~'^[A-Za-z0-9._-]{1,512}$' OR digest IS NULL OR digest!~'^[a-f0-9]{64}$'
 OR (d.action IN ('part','finish') AND provider IS DISTINCT FROM a.provider_session) THEN RAISE EXCEPTION 'Inspection evidence conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.storage_recovery_jobs_v2 SET evidence=jsonb_build_object('kind','positive-observation','providerId',provider,'operationId',d.operation_id,'intentDigest',d.intent_digest,'evidenceDigest',digest),completed_at=clock_timestamp() WHERE job_id=j.job_id AND completed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Inspection completion denied';END IF;
 RETURN true;
END $observe$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.user_inspection_job_v4(uuid,uuid,boolean),public.tw_user_recovery_open_v4(text,text),public.tw_user_recovery_observe_v4(text,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
