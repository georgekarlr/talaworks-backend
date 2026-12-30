-- Restore existing sessions without writes and avoid repeated access work.
-- The grant checks, seat rules, first-login path and API signatures stay in place.
begin;
-- Apply inside one transaction only. Keep the deployed signatures, owners,
-- search paths, access rules and ACLs. Refuse any unreviewed definition.
set local lock_timeout='2s';
set local statement_timeout='12s';
do $guard$
begin
 if exists (select from (values
   ('tw_identity.bootstrap()','2d11ed1628df98d36f0258909e5ddf87'),
   ('tw_billing_private.subscription_summary_v1(uuid,uuid)','fc25c8a63236ee78c4a99f58cc0ce6fa'),
   ('tw_identity.org_projection(uuid,uuid)','5a96de35c16ecbfade3ab2a5dbef53a0'),
   ('tw_identity.data_staff_detail(uuid,uuid,uuid)','7f8e34466c2571ad956d9646154781f1')
 ) expected(sig,fingerprint)
 left join pg_catalog.pg_proc p on p.oid=to_regprocedure(expected.sig)
 where md5(pg_catalog.pg_get_functiondef(p.oid)) is distinct from expected.fingerprint
    or pg_get_userbyid(p.proowner)<>'postgres')
 then raise exception 'Receipt path changed. Review definitions before applying.';end if;
end $guard$;

CREATE OR REPLACE FUNCTION tw_identity.bootstrap()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); u auth.users%rowtype; p tw_identity.principals%rowtype; i tw_identity.identities%rowtype; sess auth.sessions%rowtype;
begin
 if exists(select 1 from tw_attachment_http_private.registry where subject=a)
 then raise exception 'Account unavailable' using errcode='42501';end if;
 -- A bound device normally has both rows. Keep the same verified actor,
 -- native issuer, session and active-state requirements. Select only the
 -- response fields and avoid conflict checks on two existing records.
 select usr.email, s.id, s.created_at, pr.state, pr.created_at,
        ident.id, ident.kind, ident.issuer, ident.subject, ident.verified_at, ident.status
 into u.email, sess.id, sess.created_at, p.state, p.created_at,
      i.id, i.kind, i.issuer, i.subject, i.verified_at, i.status
 from auth.users usr
 join auth.sessions s on s.user_id=usr.id and s.id=(auth.jwt()->>'session_id')::uuid
 join tw_identity.principals pr on pr.id=usr.id and pr.state='active'
 join tw_identity.identities ident on ident.principal_id=usr.id
   and ident.issuer='talaworks://auth' and ident.subject=usr.id::text and ident.status='active'
 where usr.id=a;
 if not found then
  -- First sign-in, missing bindings and inactive accounts use the original
  -- provisioning and conflict handling, including the strict session lookup.
  select * into strict u from auth.users where id=a;
  select * into strict sess from auth.sessions where user_id=a and id::text=auth.jwt()->>'session_id';
  insert into tw_identity.principals(id) values(a) on conflict(id) do nothing;
  select * into strict p from tw_identity.principals where id=a;
  if p.state<>'active' then raise exception 'Account unavailable' using errcode='42501'; end if;
  insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
  values(a,'talaworks://auth',a::text,'native_tala',u.email_confirmed_at) on conflict(issuer,subject) do nothing;
  select * into strict i from tw_identity.identities where issuer='talaworks://auth' and subject=a::text and principal_id=a and status='active';
 end if;
 return jsonb_build_object(
  'principal',jsonb_build_object('principalId',a,'displayName',u.email,'primaryEmail',u.email,'accountState',p.state,'createdAt',p.created_at),
  'session',jsonb_build_object('sessionId',sess.id,'principalId',a,'activeIdentityId',i.id,'authMethod','native_tala','providerIssuer','talaworks://auth','authenticatedAt',sess.created_at),
  'identities',jsonb_build_array(jsonb_build_object('identityId',i.id,'principalId',a,'providerKind',i.kind,'issuer',i.issuer,'subject',i.subject,'emailHint',u.email,'displayLabel','TalaWorks Authentication','verifiedAt',i.verified_at,'status',i.status)),
  'auditEntries','[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION tw_billing_private.subscription_summary_v1(p_org uuid, p_actor uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 -- Reuse a single stable decision within this statement only.
 WITH decision AS MATERIALIZED (
   SELECT tw_billing_private.access_v1(p_org,p_actor) AS access
 )
 SELECT jsonb_build_object('access',d.access) ||
 CASE WHEN p_actor=o.owner_id THEN jsonb_build_object(
  'staffSeats',coalesce(t.staff_seats,0),'expiresAt',coalesce(t.ends_at,tw_billing_private.last_subscription_end_v1(o.id)),
  'fileBytes',coalesce(t.file_bytes,0),'databaseBytes',coalesce(t.database_bytes,0),
  'revision',coalesce(s.revision,0),'priority',coalesce(s.priority,'{}'::uuid[]),
  'staffOrder',ARRAY(SELECT m.principal_id FROM tw_identity.memberships m WHERE m.org_id=o.id AND m.status='active' AND m.principal_id<>o.owner_id ORDER BY m.joined_at,m.id))
 WHEN t.ends_at IS NOT NULL AND d.access='active'
 THEN jsonb_build_object('fileBytes',t.file_bytes,'databaseBytes',t.database_bytes)
 ELSE '{}'::jsonb END
 FROM tw_identity.organizations o CROSS JOIN decision d LEFT JOIN tw_billing_private.annual_term_v1(o.id) t ON true
 LEFT JOIN tw_billing_private.seat_preferences_v1 s ON s.org_id=o.id WHERE o.id=p_org
$function$;

CREATE OR REPLACE FUNCTION tw_identity.org_projection(p_org uuid, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o tw_identity.organizations%rowtype; roster jsonb; subscription jsonb;
begin
 -- The private summary already contains the current access decision.
 -- Refuse a missing organization, membership or decision before the roster.
 subscription:=tw_billing_private.subscription_summary_v1(p_org,p_actor);
 if subscription->>'access' is null then raise exception 'Access denied' using errcode='42501'; end if;
 select * into strict o from tw_identity.organizations where id=p_org;
 select coalesce(jsonb_agg(jsonb_build_object('membershipId',m.id,'organizationId',m.org_id,'principalId',m.principal_id,
 'displayName',coalesce((select nullif(sp.details->>'fullName','') from tw_identity.organization_staff_v1 sp
  where sp.org_id=m.org_id and sp.staff=m.principal_id and m.status='active'),u.email),'email',u.email,'status',m.status,'joinedAt',m.joined_at,
 'orgGrants',jsonb_build_object('isOrgOwner',m.principal_id=o.owner_id,'manageOrgSettings',m.principal_id=o.owner_id,
 'manageOrgDirectory',m.principal_id=o.owner_id,'createGroups',m.can_create_groups or m.principal_id=o.owner_id,'manageRetentionFloor',m.principal_id=o.owner_id)) order by m.joined_at),'[]'::jsonb)
 into roster from tw_identity.memberships m join auth.users u on u.id=m.principal_id where m.org_id=p_org and (o.owner_id=p_actor or m.principal_id=p_actor);
 return jsonb_build_object('organizationId',o.id,'displayName',o.name,'status',o.status,'ownerPrincipalId',o.owner_id,
 'createdAt',o.created_at,'updatedAt',o.updated_at,'accentColor','#2563eb','accentColorDark','#60a5fa','logoInitials',upper(left(o.name,2)),
 'subscription',subscription,'memberships',roster,'authPolicy',jsonb_build_object('allowNativeTala',true,'approvedExternalProviders','[]'::jsonb),
 'retentionFloor',jsonb_build_object('minimumInputFileRetentionDays',0,'minimumOutputFileRetentionDays',0,'minimumRecordRetentionDays',0,'defaultDisposalMode','keep_manual','noticeGraceDays',30,'requireTwoStepDisposalApproval',true,'updatedAt',o.updated_at,'updatedByPrincipalId',o.owner_id));
end $function$;

CREATE OR REPLACE FUNCTION tw_identity.data_staff_detail(p_org uuid, p_group uuid, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); v_role text; stage_level integer; r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; st jsonb; allowed text[]:='{}'; g tw_identity.groups%rowtype;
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
 st:=tw_identity.data_case_state(p_id);
 if stage_level=2 and g.status<>'archived' and r.applicant_id<>a then
  if st->>'state'='received' and v_role in ('Owner','Manager','Processor','Approver') then allowed:=array['start_review'];
  elsif st->>'state'='in_review' and v_role in ('Owner','Manager','Approver') then allowed:=array['approve','reject'];
  elsif st->>'state' in ('approved','rejected') and v_role in ('Owner','Manager','Approver') then allowed:=array['close'];end if;
 end if;
 if 'approve'=any(allowed) and exists(select 1 from tw_identity.stage_outputs_v1(r) x where x.org_id=r.org_id and x.group_id=r.group_id and x.rule_version=r.rule_version and x.policy<>'status_only') and not exists(select 1 from tw_identity.approval_output_releases x where x.submission_id=r.id) then allowed:=array_remove(allowed,'approve');end if;
 if r.interactive_state is not null and cardinality(allowed)>0 then
   allowed:=array(select command from unnest(allowed) command where tw_identity.decision_permitted_v1(r,a,command));
  end if;
  return jsonb_build_object('submission',tw_identity.data_submission_projection(r),'groupName',g.name,'metadataFields',v.metadata_fields,'applicant',tw_identity.applicant_label_v1(r.id),'workflow',tw_identity.authored_workflow_v1(r.id,st),'allowedCommands',case when 'approve'=any(allowed) and tw_identity.appointment_pending_v1(r) then to_jsonb(allowed)-'approve' else to_jsonb(allowed) end);
end $function$;
commit;
