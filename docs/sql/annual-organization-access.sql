-- Annual organization access. Verified settlement remains the only source of access.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

CREATE TABLE tw_billing_private.seat_preferences_v1 (
 org_id uuid PRIMARY KEY REFERENCES tw_identity.organizations(id) ON DELETE CASCADE,
 priority uuid[] NOT NULL DEFAULT '{}',
 revision integer NOT NULL CHECK(revision>0),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE tw_billing_private.seat_preferences_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.seat_preferences_v1 FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION tw_billing_private.annual_term_v1(p_org uuid)
RETURNS TABLE(ends_at timestamptz, staff_seats integer, file_bytes bigint, database_bytes bigint)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $term$
 SELECT i.period_end,i.billable_members-1,
   1000000000::bigint+i.managed_storage_tb::bigint*1000000000000,
   (1::bigint+i.additional_database_gb)*1000000000
 FROM tw_billing_private.organization_entitlement e
 JOIN tw_billing_private.organization_invoices i ON i.org_id=e.org_id AND i.invoice_id=e.invoice_id
 JOIN tw_billing_private.organization_payment_receipts r ON r.invoice_id=i.invoice_id
 JOIN tw_billing_private.organization_checkout_binding c ON c.invoice_id=i.invoice_id
  AND c.merchant_reference=i.merchant_reference AND c.checkout_id=r.provider_checkout_id
 WHERE e.org_id=p_org AND i.interval_months=12
  AND i.period_start<=statement_timestamp() AND statement_timestamp()<i.period_end
  AND i.payable_currency=r.currency AND i.payable_minor=r.paid_minor AND i.merchant_reference=r.merchant_reference
$term$;

-- Owner is outside the ranked pool. A revoked membership releases its seat.
CREATE FUNCTION tw_billing_private.roster_v1(p_org uuid)
RETURNS TABLE(principal uuid,position_no bigint)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $roster$
 SELECT m.principal_id,row_number() over(order by array_position(s.priority,m.principal_id) nulls last,m.joined_at,m.id)
 FROM tw_identity.memberships m JOIN tw_identity.organizations o ON o.id=m.org_id
 LEFT JOIN tw_billing_private.seat_preferences_v1 s ON s.org_id=o.id
 WHERE m.org_id=p_org AND m.status='active' AND m.principal_id<>o.owner_id AND o.status='active'
$roster$;

CREATE FUNCTION tw_billing_private.access_v1(p_org uuid,p_actor uuid)
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $access$
 SELECT CASE WHEN a.ends_at IS NULL THEN
  CASE WHEN EXISTS (SELECT 1 FROM tw_billing_private.organization_payment_receipts r JOIN tw_billing_private.organization_invoices i USING(invoice_id)
   WHERE i.org_id=o.id AND i.period_end<=statement_timestamp()) THEN 'expired' ELSE 'unsubscribed' END
 WHEN o.owner_id=p_actor OR EXISTS (SELECT 1 FROM tw_billing_private.roster_v1(o.id) s WHERE s.principal=p_actor AND s.position_no<=a.staff_seats)
 THEN 'active' ELSE 'seat_required' END
 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id
 LEFT JOIN tw_billing_private.annual_term_v1(o.id) a ON true
 WHERE o.id=p_org AND o.status='active' AND m.status='active' AND m.principal_id=p_actor
$access$;

CREATE FUNCTION tw_billing_private.subscription_summary_v1(p_org uuid,p_actor uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $summary$
 SELECT jsonb_build_object('access',tw_billing_private.access_v1(o.id,p_actor)) ||
 CASE WHEN p_actor=o.owner_id THEN jsonb_build_object(
  'staffSeats',coalesce(t.staff_seats,0),'expiresAt',t.ends_at,
  'fileBytes',coalesce(t.file_bytes,0),'databaseBytes',coalesce(t.database_bytes,0),
  'revision',coalesce(s.revision,0),'priority',coalesce(s.priority,'{}'::uuid[]),
  'staffOrder',ARRAY(SELECT m.principal_id FROM tw_identity.memberships m WHERE m.org_id=o.id AND m.status='active' AND m.principal_id<>o.owner_id ORDER BY m.joined_at,m.id))
 ELSE '{}'::jsonb END
 FROM tw_identity.organizations o LEFT JOIN tw_billing_private.annual_term_v1(o.id) t ON true
 LEFT JOIN tw_billing_private.seat_preferences_v1 s ON s.org_id=o.id WHERE o.id=p_org
$summary$;

CREATE FUNCTION tw_billing_private.assert_new_workspace_v1(p_actor uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $new$
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended('tw-org-create:'||p_actor::text,0));
 IF EXISTS (SELECT 1 FROM tw_identity.organizations o WHERE o.owner_id=p_actor AND o.status='active'
    AND NOT EXISTS(SELECT 1 FROM tw_billing_private.annual_term_v1(o.id))) THEN
   RAISE EXCEPTION 'Subscribe to the existing organization first' USING errcode='23505';
 END IF;
END
$new$;

-- A provider scheduler must also validate the add-on mandate and due date.
CREATE FUNCTION tw_billing_private.addon_renewal_allowed_v1(p_org uuid,p_owner uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $renew$
 SELECT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id
 WHERE o.id=p_org AND o.status='active' AND o.owner_id=p_owner AND m.status='active' AND EXISTS(SELECT 1 FROM tw_billing_private.annual_term_v1(o.id)))
$renew$;

REVOKE ALL ON FUNCTION tw_billing_private.annual_term_v1(uuid),tw_billing_private.roster_v1(uuid),
 tw_billing_private.access_v1(uuid,uuid),tw_billing_private.subscription_summary_v1(uuid,uuid),
 tw_billing_private.assert_new_workspace_v1(uuid),tw_billing_private.addon_renewal_allowed_v1(uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION tw_identity.set_seat_priority_v1(p_org uuid,p_revision integer,p_priority uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $seats$
DECLARE a uuid:=tw_identity.actor(); v integer;
BEGIN
 PERFORM tw_identity.require_owner(p_org,a);
 SELECT coalesce((SELECT revision FROM tw_billing_private.seat_preferences_v1 WHERE org_id=p_org),0) INTO v;
 IF v IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Seat order changed' USING errcode='40001'; END IF;
 IF p_priority IS NULL OR coalesce(array_ndims(p_priority),1)<>1 OR cardinality(p_priority)>500 OR
    (SELECT count(distinct x) FROM unnest(p_priority) x)<>cardinality(p_priority) OR
    EXISTS (SELECT 1 FROM unnest(p_priority) x WHERE NOT EXISTS(
       SELECT 1 FROM tw_billing_private.roster_v1(p_org) r WHERE r.principal=x))
 THEN RAISE EXCEPTION 'Invalid staff selection' USING errcode='22023'; END IF;
 INSERT INTO tw_billing_private.seat_preferences_v1(org_id,priority,revision) VALUES(p_org,p_priority,v+1)
 ON CONFLICT(org_id) DO UPDATE SET priority=excluded.priority,revision=excluded.revision,updated_at=clock_timestamp();
 RETURN tw_identity.org_projection(p_org,a);
END
$seats$;
CREATE FUNCTION public.tw_c2_seat_priority(p_org uuid,p_revision integer,p_priority uuid[])
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_identity.set_seat_priority_v1(p_org,p_revision,p_priority)
$rpc$;
REVOKE ALL ON FUNCTION tw_identity.set_seat_priority_v1(uuid,integer,uuid[]),public.tw_c2_seat_priority(uuid,integer,uuid[]) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION tw_identity.set_seat_priority_v1(uuid,integer,uuid[]),public.tw_c2_seat_priority(uuid,integer,uuid[]) TO authenticated;

CREATE OR REPLACE FUNCTION tw_identity.member_of(p_org uuid, p_actor uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce(tw_billing_private.access_v1(p_org,p_actor)='active',false)
$function$
;

CREATE OR REPLACE FUNCTION tw_identity.org_projection(p_org uuid, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o tw_identity.organizations%rowtype; roster jsonb;
begin
 if tw_billing_private.access_v1(p_org,p_actor) is null then raise exception 'Access denied' using errcode='42501'; end if;
 select * into strict o from tw_identity.organizations where id=p_org;
 select coalesce(jsonb_agg(jsonb_build_object('membershipId',m.id,'organizationId',m.org_id,'principalId',m.principal_id,
 'displayName',u.email,'email',u.email,'status',m.status,'joinedAt',m.joined_at,
 'orgGrants',jsonb_build_object('isOrgOwner',m.principal_id=o.owner_id,'manageOrgSettings',m.principal_id=o.owner_id,
 'manageOrgDirectory',m.principal_id=o.owner_id,'createGroups',m.can_create_groups or m.principal_id=o.owner_id,'manageRetentionFloor',m.principal_id=o.owner_id)) order by m.joined_at),'[]'::jsonb)
 into roster from tw_identity.memberships m join auth.users u on u.id=m.principal_id where m.org_id=p_org and (o.owner_id=p_actor or m.principal_id=p_actor);
 return jsonb_build_object('organizationId',o.id,'displayName',o.name,'status',o.status,'ownerPrincipalId',o.owner_id,
 'createdAt',o.created_at,'updatedAt',o.updated_at,'accentColor','#2563eb','accentColorDark','#60a5fa','logoInitials',upper(left(o.name,2)),
 'subscription',tw_billing_private.subscription_summary_v1(p_org,p_actor),'memberships',roster,'authPolicy',jsonb_build_object('allowNativeTala',true,'approvedExternalProviders','[]'::jsonb),
 'retentionFloor',jsonb_build_object('minimumInputFileRetentionDays',0,'minimumOutputFileRetentionDays',0,'minimumRecordRetentionDays',0,'defaultDisposalMode','keep_manual','noticeGraceDays',30,'requireTwoStepDisposalApproval',true,'updatedAt',o.updated_at,'updatedByPrincipalId',o.owner_id));
end $function$
;

CREATE OR REPLACE FUNCTION tw_identity.create_org(p_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); oid uuid;
begin
 perform tw_identity.bootstrap();
 if p_name is null or length(btrim(p_name)) not between 1 and 120 then raise exception 'Invalid name' using errcode='22023'; end if;
 perform tw_billing_private.assert_new_workspace_v1(a);
 insert into tw_identity.organizations(name,owner_id) values(btrim(p_name),a) returning id into oid;
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(oid,a,true);
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,oid,'organization_created',oid);
 return tw_identity.org_projection(oid,a);
end $function$
;

CREATE OR REPLACE FUNCTION tw_identity.native_applicant_eligible(p_org uuid, p_group uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor();
begin
 return exists(select 1 from tw_identity.groups g join tw_identity.organizations o on o.id=g.org_id
 join tw_identity.group_intake_settings s on s.org_id=g.org_id and s.group_id=g.id
 join tw_identity.principals p on p.id=a
 join tw_identity.identities i on i.principal_id=a
 where exists(select 1 from tw_billing_private.annual_term_v1(p_org)) and g.org_id=p_org and g.id=p_group and g.status='active' and o.status='active' and p.state='active'
 and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=a::text and i.status='active'
 and (s.eligibility_mode='open_authenticated' or exists(select 1 from tw_identity.group_applicants x where x.org_id=p_org and x.group_id=p_group and x.principal_id=a)));
end $function$
;

CREATE OR REPLACE FUNCTION tw_identity.data_draft_command(p_id uuid, p_revision integer, p_command text, p_values jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; org uuid; grp uuid;
begin
 perform tw_identity.require_data_intake();
 if p_command is null or p_command not in ('save','submit','discard') or p_revision is null or p_revision<1 then raise exception 'Invalid command' using errcode='22023';end if;
 if p_command in ('submit','discard') and p_values is not null then raise exception 'Submit saved values only' using errcode='22023';end if;
 select org_id,group_id into org,grp from tw_identity.data_submissions where id=p_id and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=org for update;
 if not exists(select 1 from tw_billing_private.annual_term_v1(org)) then raise exception 'Subscription required' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=org and id=grp for update;
 select * into r from tw_identity.data_submissions where id=p_id and applicant_id=a for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 -- Same draft, same submitted result after a lost response. No second receipt.
 if r.status='submitted' and p_command='submit' and p_revision=r.revision-1 then return tw_identity.data_submission_projection(r);end if;
 if r.status='discarded' and p_command='discard' and p_revision=r.revision-1 then return tw_identity.data_submission_projection(r);end if;
 if r.status<>'draft' or p_revision<>r.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 -- A draft owner can discard obsolete or no-longer-eligible drafts; preserve the retry key.
 if p_command='discard' then
  if exists(select 1 from tw_identity.attachment_reservations where submission_id=r.id and released_at is null) then raise exception 'Attachments require verified cleanup before discard' using errcode='40001';end if;
  update tw_identity.data_submissions set status='discarded',metadata_values='{}'::jsonb,revision=revision+1,updated_at=now() where id=r.id returning * into r;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,org,'data_draft_discarded',r.id);
  return tw_identity.data_submission_projection(r);
 end if;
 v:=tw_identity.data_rule_for_applicant(org,grp);
 if r.rule_version<>v.version then raise exception 'Rules changed; draft cannot be submitted under old rules' using errcode='40001';end if;
 if p_command='save' then
  perform tw_identity.validate_data_values(v.metadata_fields,p_values,false);
  update tw_identity.data_submissions set metadata_values=p_values,revision=revision+1,updated_at=now() where id=r.id returning * into r;
 else
  perform tw_identity.validate_data_values(v.metadata_fields,r.metadata_values,true);
  perform tw_identity.data_repeat_check(org,grp,a,v.repeat_policy);
  update tw_identity.data_submissions set status='submitted',receipt_id=gen_random_uuid(),submitted_at=now(),updated_at=now(),revision=revision+1 where id=r.id returning * into r;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,org,'data_submission_received',r.id);
 end if;
 return tw_identity.data_submission_projection(r);
end $function$
;

CREATE OR REPLACE FUNCTION tw_identity.invite(p_org uuid, p_email text, p_create boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); e text:=lower(btrim(p_email)); iid uuid;
begin
 perform tw_identity.require_owner(p_org,a);
 if not exists(select 1 from tw_billing_private.annual_term_v1(p_org) t
   where t.staff_seats>(select count(*) from tw_billing_private.roster_v1(p_org))) then
  raise exception 'No available staff seat' using errcode='42501'; end if;
 if e is null or length(e) not between 3 and 254 or e !~ '^[^[:space:]@]+@[^[:space:]@]+$' then raise exception 'Invalid email' using errcode='22023'; end if;
 if exists(select 1 from tw_identity.memberships m join auth.users u on u.id=m.principal_id where m.org_id=p_org and m.status='active' and lower(u.email)=e) then raise exception 'Already a member' using errcode='23505'; end if;
 update tw_identity.invitations set revoked_at=now() where org_id=p_org and invited_email=e and accepted_at is null and revoked_at is null and expires_at<=now();
 insert into tw_identity.invitations(org_id,invited_email,invited_by,can_create_groups) values(p_org,e,a,coalesce(p_create,false)) returning id into iid;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'invitation_created',iid);
 return jsonb_build_object('invitationId',iid,'status','pending');
end $function$
;

CREATE OR REPLACE FUNCTION tw_identity.accept_invite(p_invite uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); e text; v tw_identity.invitations%rowtype;
begin
 perform tw_identity.bootstrap();
 select lower(email) into e from auth.users where id=a;
 select * into v from tw_identity.invitations where id=p_invite and invited_email=e;
 if not found then raise exception 'Invitation unavailable' using errcode='42501'; end if;
 perform 1 from tw_identity.organizations where id=v.org_id and status='active' for update;
 if not found then raise exception 'Invitation unavailable' using errcode='42501'; end if;
 select * into v from tw_identity.invitations where id=p_invite and invited_email=e and revoked_at is null and expires_at>now() and accepted_at is null for update;
 if not found then raise exception 'Invitation unavailable' using errcode='42501'; end if;
 if not exists(select 1 from tw_billing_private.annual_term_v1(v.org_id) t
   where t.staff_seats>(select count(*) from tw_billing_private.roster_v1(v.org_id))) then
  raise exception 'No available staff seat' using errcode='42501'; end if;
 -- Revoked group grants never revive on rejoining.
 delete from tw_identity.group_grants where org_id=v.org_id and principal_id=a and exists(select 1 from tw_identity.memberships m where m.org_id=v.org_id and m.principal_id=a and m.status='revoked');
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(v.org_id,a,v.can_create_groups)
 on conflict(org_id,principal_id) do update set status='active',can_create_groups=excluded.can_create_groups,joined_at=now()
 where tw_identity.memberships.status='revoked';
 update tw_identity.invitations set accepted_by=a,accepted_at=now() where id=v.id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,v.org_id,'invitation_accepted',v.id);
 return tw_identity.org_projection(v.org_id,a);
end $function$
;

CREATE OR REPLACE FUNCTION tw_identity.revoke_member(p_org uuid, p_target uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor();
begin
 perform tw_identity.require_owner(p_org,a);
 if a=p_target or exists(select 1 from tw_identity.groups where org_id=p_org and owner_id=p_target) then raise exception 'Transfer ownership first' using errcode='22023'; end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,subject_principal_id,previous_group_role,new_group_role,group_revision)
 select a,p_org,'group_role_revoked_by_org',g.id,p_target,r.preset,null,g.revision+1
 from tw_identity.group_grants r join tw_identity.groups g on g.org_id=r.org_id and g.id=r.group_id
 where r.org_id=p_org and r.principal_id=p_target;
 update tw_identity.groups g set revision=g.revision+1 where g.org_id=p_org and exists(select 1 from tw_identity.group_grants r where r.org_id=p_org and r.group_id=g.id and r.principal_id=p_target);
 delete from tw_identity.group_grants where org_id=p_org and principal_id=p_target;
 update tw_identity.memberships set status='revoked',can_create_groups=false where org_id=p_org and principal_id=p_target and status='active';
 if not found then raise exception 'Member unavailable' using errcode='42501'; end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'membership_revoked',p_target);
 update tw_billing_private.seat_preferences_v1 set priority=array_remove(priority,p_target),revision=revision+1,updated_at=clock_timestamp()
 where org_id=p_org and p_target=any(priority);
 return tw_identity.org_projection(p_org,a);
end $function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.paid_managed_bytes_v3(p_org uuid, p_additional integer)
 RETURNS bigint
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT 1000000000::bigint+i.managed_storage_tb::bigint*1000000000000::bigint
 FROM tw_billing_private.organization_entitlement e
 JOIN tw_billing_private.organization_invoices i ON i.invoice_id=e.invoice_id AND i.org_id=e.org_id
 JOIN tw_billing_private.organization_payment_receipts r ON r.invoice_id=i.invoice_id
 JOIN tw_billing_private.organization_checkout_binding c ON c.invoice_id=i.invoice_id AND c.checkout_id=r.provider_checkout_id AND c.merchant_reference=r.merchant_reference
 WHERE i.interval_months=12 AND e.org_id=p_org AND i.additional_database_gb=p_additional
 AND i.period_start<=clock_timestamp() AND clock_timestamp()<i.period_end
 AND i.payable_currency=r.currency AND i.payable_minor=r.paid_minor AND i.merchant_reference=r.merchant_reference
$function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.current_organization_entitlement(p_org uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object(
  'organizationId',i.org_id,'invoiceId',i.invoice_id,'periodStart',i.period_start,'periodEnd',i.period_end,
  'active',i.period_start<=statement_timestamp() AND statement_timestamp()<i.period_end,
  'additionalDatabaseGb',i.additional_database_gb,
  'databaseLimitBytes',(1::bigint+i.additional_database_gb)*1000000000::bigint,
  'managedStorageTb',i.managed_storage_tb,
  'managedStorageLimitBytes',1000000000::bigint+i.managed_storage_tb::bigint*1000000000000::bigint
 )
 FROM tw_billing_private.organization_entitlement e
 JOIN tw_billing_private.organization_invoices i ON i.invoice_id=e.invoice_id AND i.org_id=e.org_id
 JOIN tw_billing_private.organization_payment_receipts r ON r.invoice_id=i.invoice_id
 WHERE e.org_id=p_org
$function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.issue_approved_organization_invoice(p_org uuid, p_payer uuid, p_key uuid, p_database_gb integer, p_managed_tb integer, p_period_start timestamp with time zone, p_months integer, p_payable_minor bigint, p_quote_ref text, p_merchant_ref text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE n integer;v tw_billing_private.organization_invoices%rowtype;ends timestamptz;
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 IF p_org IS NULL OR p_payer IS NULL OR p_key IS NULL OR p_period_start IS NULL OR p_months IS NULL OR p_months<>12 OR p_period_start>clock_timestamp()+interval '31 days' OR p_period_start<clock_timestamp()-interval '31 days' THEN RAISE EXCEPTION 'Invalid invoice scope' USING errcode='22023';END IF;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=p_org AND o.owner_id=p_payer AND o.status='active' AND m.status='active' FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payer unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=p_org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota unavailable' USING errcode='42501';END IF;
 ends:=p_period_start+make_interval(months=>p_months);
 SELECT * INTO v FROM tw_billing_private.organization_invoices WHERE request_key=p_key;
 IF FOUND THEN
  IF (v.org_id,v.payer_id,v.additional_database_gb,v.managed_storage_tb,v.period_start,v.interval_months,v.payable_minor,v.approved_quote_reference,v.merchant_reference) IS DISTINCT FROM (p_org,p_payer,p_database_gb,p_managed_tb,p_period_start,p_months,p_payable_minor,p_quote_ref,p_merchant_ref) THEN RAISE EXCEPTION 'Invoice request conflict' USING errcode='40001';END IF;
  RETURN v.invoice_id;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices i WHERE i.org_id=p_org AND i.period_start<ends AND i.period_end>p_period_start) THEN RAISE EXCEPTION 'Overlapping invoice period' USING errcode='40001';END IF;
 SELECT count(DISTINCT principal_id)::integer INTO n FROM tw_identity.memberships WHERE org_id=p_org AND status='active';
 IF n<1 THEN RAISE EXCEPTION 'No eligible payer' USING errcode='42501';END IF;
 INSERT INTO tw_billing_private.organization_invoices(org_id,payer_id,request_key,billable_members,additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,payable_currency,payable_minor,approved_quote_reference,merchant_reference)
 VALUES(p_org,p_payer,p_key,n,p_database_gb,p_managed_tb,p_period_start,ends,p_months,'PHP',p_payable_minor,p_quote_ref,p_merchant_ref) RETURNING invoice_id INTO v.invoice_id;
 RETURN v.invoice_id;
END $function$
;

CREATE OR REPLACE FUNCTION tw_billing_private.issue_annual_workspace_invoice_v1(p_org uuid, p_payer uuid, p_key uuid, p_database_gb integer, p_managed_tb integer, p_period_start timestamp with time zone, p_staff_seats integer, p_payable_minor bigint, p_quote_ref text, p_merchant_ref text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE n integer; p_months constant integer:=12;v tw_billing_private.organization_invoices%rowtype;ends timestamptz;
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN RAISE EXCEPTION 'Billing administrator required' USING errcode='42501';END IF;
 IF p_org IS NULL OR p_payer IS NULL OR p_key IS NULL OR p_period_start IS NULL OR p_staff_seats IS NULL OR p_staff_seats NOT BETWEEN 0 AND 999999999 OR p_period_start>clock_timestamp()+interval '31 days' OR p_period_start<clock_timestamp()-interval '31 days' THEN RAISE EXCEPTION 'Invalid invoice scope' USING errcode='22023';END IF;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=p_org AND o.owner_id=p_payer AND o.status='active' AND m.status='active' FOR UPDATE OF o;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payer unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=p_org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota unavailable' USING errcode='42501';END IF;
 ends:=p_period_start+make_interval(months=>p_months);
 SELECT * INTO v FROM tw_billing_private.organization_invoices WHERE request_key=p_key;
 IF FOUND THEN
  IF v.billable_members<>1+p_staff_seats OR (v.org_id,v.payer_id,v.additional_database_gb,v.managed_storage_tb,v.period_start,v.interval_months,v.payable_minor,v.approved_quote_reference,v.merchant_reference) IS DISTINCT FROM (p_org,p_payer,p_database_gb,p_managed_tb,p_period_start,p_months,p_payable_minor,p_quote_ref,p_merchant_ref) THEN RAISE EXCEPTION 'Invoice request conflict' USING errcode='40001';END IF;
  RETURN v.invoice_id;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_billing_private.organization_invoices i WHERE i.org_id=p_org AND i.period_start<ends AND i.period_end>p_period_start) THEN RAISE EXCEPTION 'Overlapping invoice period' USING errcode='40001';END IF;
 -- Seats are reusable capacity, separate from the current headcount.
 n:=1+p_staff_seats;
 INSERT INTO tw_billing_private.organization_invoices(org_id,payer_id,request_key,billable_members,additional_database_gb,managed_storage_tb,period_start,period_end,interval_months,payable_currency,payable_minor,approved_quote_reference,merchant_reference)
 VALUES(p_org,p_payer,p_key,n,p_database_gb,p_managed_tb,p_period_start,ends,p_months,'PHP',p_payable_minor,p_quote_ref,p_merchant_ref) RETURNING invoice_id INTO v.invoice_id;
 RETURN v.invoice_id;
END $function$
;
REVOKE ALL ON FUNCTION tw_billing_private.issue_annual_workspace_invoice_v1(uuid,uuid,uuid,integer,integer,timestamptz,integer,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role;
DO $verify$
BEGIN
 IF has_function_privilege('anon','public.tw_c2_seat_priority(uuid,integer,uuid[])','EXECUTE')
 OR has_function_privilege('authenticated','tw_billing_private.annual_term_v1(uuid)','EXECUTE')
 OR NOT has_function_privilege('authenticated','public.tw_c2_seat_priority(uuid,integer,uuid[])','EXECUTE')
 OR EXISTS (SELECT 1 FROM tw_identity.organizations o WHERE o.status='active' AND NOT EXISTS(SELECT 1 FROM tw_billing_private.annual_term_v1(o.id))
  AND (tw_identity.member_of(o.id,o.owner_id) OR tw_billing_private.addon_renewal_allowed_v1(o.id,o.owner_id)))
 THEN RAISE EXCEPTION 'Annual access validation failed'; END IF;
END
$verify$;

DO $test$
DECLARE o record;
BEGIN
 FOR o IN SELECT id,owner_id FROM tw_identity.organizations WHERE status='active' AND NOT EXISTS(SELECT 1 FROM tw_billing_private.annual_term_v1(id)) LOOP
  IF tw_identity.org_projection(o.id,o.owner_id)#>>'{subscription,access}' NOT IN ('unsubscribed','expired') THEN RAISE EXCEPTION 'Missing owner state';END IF;
  BEGIN
   PERFORM tw_billing_private.assert_new_workspace_v1(o.owner_id);
   RAISE EXCEPTION 'Duplicate unpaid organization accepted';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  BEGIN
   PERFORM tw_identity.group_directory_lock(o.id,o.owner_id);
   RAISE EXCEPTION 'Unpaid workspace available';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
END
$test$;
