-- C2 migration CANDIDATE: test in an isolated Supabase database before generating/applying a migration.
-- Do not expose tw_identity via Data API. No old prototype import. No seed accounts.
begin;
create schema tw_identity;
revoke all on schema tw_identity from public, anon, authenticated;
create table tw_identity.principals (
 id uuid primary key references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 state text not null default 'active' check(state in ('active','locked','deactivated'))
);
create table tw_identity.identities (
 id uuid primary key default gen_random_uuid(),
 principal_id uuid not null references tw_identity.principals(id),
 issuer text not null, subject text not null,
 kind text not null check(kind in ('native_tala','external_oidc','trusted_server_handoff')),
 verified_at timestamptz not null,
 status text not null default 'active' check(status in ('active','revoked')),
 unique(issuer,subject)
);
create table tw_identity.organizations (
 id uuid primary key default gen_random_uuid(),
 name text not null check(length(btrim(name)) between 1 and 120),
 owner_id uuid not null references tw_identity.principals(id),
 status text not null default 'active' check(status in ('active','archived')),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table tw_identity.memberships (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null references tw_identity.organizations(id),
 principal_id uuid not null references tw_identity.principals(id),
 status text not null default 'active' check(status in ('active','revoked')),
 can_create_groups boolean not null default false,
 joined_at timestamptz not null default now(), unique(org_id,principal_id)
);
create table tw_identity.invitations (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null references tw_identity.organizations(id),
 invited_email text not null check(length(invited_email) between 3 and 254),
 invited_by uuid not null references tw_identity.principals(id),
 can_create_groups boolean not null default false,
 created_at timestamptz not null default now(), expires_at timestamptz not null default now()+interval '7 days',
 accepted_by uuid references tw_identity.principals(id), accepted_at timestamptz, revoked_at timestamptz
);
create unique index one_pending_invite on tw_identity.invitations(org_id,invited_email) where accepted_at is null and revoked_at is null;
create table tw_identity.groups (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null references tw_identity.organizations(id),
 name text not null check(length(btrim(name)) between 1 and 120),
 owner_id uuid not null,
 status text not null default 'active' check(status in ('active','paused','archived')),
 created_at timestamptz not null default now(),
 unique(org_id,id), foreign key(org_id,owner_id) references tw_identity.memberships(org_id,principal_id)
);
create table tw_identity.group_grants (
 org_id uuid not null, group_id uuid not null, principal_id uuid not null,
 preset text not null check(preset in ('Owner','Manager','Processor','Approver','Viewer')),
 primary key(group_id,principal_id),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id),
 foreign key(org_id,principal_id) references tw_identity.memberships(org_id,principal_id)
);
create table tw_identity.audit (
 id uuid primary key default gen_random_uuid(), actor_id uuid not null references tw_identity.principals(id),
 org_id uuid references tw_identity.organizations(id), event text not null, target_id uuid, created_at timestamptz not null default now()
);
-- Server challenge secret verifier: provision separately using high-entropy server secret.
-- Never store raw secret or credentials. Access is limited to controlled RPCs.
create table tw_identity.challenge_config (
 singleton boolean primary key default true check(singleton),
 secret_hash bytea not null check(octet_length(secret_hash)=32)
);
create table tw_identity.challenges (
 id uuid primary key default gen_random_uuid(), kid text not null check(length(kid) between 1 and 80),
 expires_at timestamptz not null default now()+interval '90 seconds'
);
create index challenges_expiry on tw_identity.challenges(expires_at);
create index memberships_principal on tw_identity.memberships(principal_id,org_id);
create index invitations_email on tw_identity.invitations(invited_email);
-- No direct client table grants or policies: default-deny RLS. Narrow private definer
-- routines deliberately perform checked operations; exposed RPCs are invoker wrappers.
do $$
declare t text;
begin
 foreach t in array array['principals','identities','organizations','memberships','invitations','groups','group_grants','audit','challenge_config','challenges'] loop
   execute format('alter table tw_identity.%I enable row level security',t);
   execute format('revoke all on tw_identity.%I from public, anon, authenticated',t);
 end loop;
end $$;
create function tw_identity.actor() returns uuid language plpgsql stable security definer set search_path='' as $$
declare a uuid:=auth.uid();
begin
 if a is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false)
 or not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id
   where u.id=a and u.email_confirmed_at is not null and u.email is not null and not u.is_anonymous
   and (u.banned_until is null or u.banned_until<now())
   and s.created_at is not null and s.id::text=auth.jwt()->>'session_id' and (s.not_after is null or s.not_after>now()))
 or exists(select 1 from tw_identity.principals p where p.id=a and p.state<>'active')
 then raise exception 'Verified session required' using errcode='42501'; end if;
 return a;
end $$;
create function tw_identity.bootstrap() returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); u auth.users%rowtype; p tw_identity.principals%rowtype; i tw_identity.identities%rowtype; sess auth.sessions%rowtype;
begin
 select * into strict u from auth.users where id=a;
 select * into strict sess from auth.sessions where user_id=a and id::text=auth.jwt()->>'session_id';
 insert into tw_identity.principals(id) values(a) on conflict(id) do nothing;
 select * into strict p from tw_identity.principals where id=a;
 if p.state<>'active' then raise exception 'Account unavailable' using errcode='42501'; end if;
 insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
 values(a,'talaworks://auth',a::text,'native_tala',u.email_confirmed_at) on conflict(issuer,subject) do nothing;
 select * into strict i from tw_identity.identities where issuer='talaworks://auth' and subject=a::text and principal_id=a and status='active';
 return jsonb_build_object(
  'principal',jsonb_build_object('principalId',a,'displayName',u.email,'primaryEmail',u.email,'accountState',p.state,'createdAt',p.created_at),
  'session',jsonb_build_object('sessionId',sess.id,'principalId',a,'activeIdentityId',i.id,'authMethod','native_tala','providerIssuer','talaworks://auth','authenticatedAt',sess.created_at),
  'identities',jsonb_build_array(jsonb_build_object('identityId',i.id,'principalId',a,'providerKind',i.kind,'issuer',i.issuer,'subject',i.subject,'emailHint',u.email,'displayLabel','TalaWorks Authentication','verifiedAt',i.verified_at,'status',i.status)),
  'auditEntries','[]'::jsonb);
end $$;
create function tw_identity.member_of(p_org uuid,p_actor uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.memberships m join tw_identity.organizations o on o.id=m.org_id where m.org_id=p_org and m.principal_id=p_actor and m.status='active' and o.status='active')
$$;
create function tw_identity.require_owner(p_org uuid,p_actor uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if not tw_identity.member_of(p_org,p_actor) or not exists(select 1 from tw_identity.organizations where id=p_org and owner_id=p_actor) then raise exception 'Access denied' using errcode='42501'; end if;
 -- Serialize owner commands on the org row; recheck after waiting.
 perform 1 from tw_identity.organizations where id=p_org and owner_id=p_actor and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501'; end if;
end $$;
create function tw_identity.org_projection(p_org uuid,p_actor uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare o tw_identity.organizations%rowtype; roster jsonb;
begin
 if not tw_identity.member_of(p_org,p_actor) then raise exception 'Access denied' using errcode='42501'; end if;
 select * into strict o from tw_identity.organizations where id=p_org;
 select coalesce(jsonb_agg(jsonb_build_object('membershipId',m.id,'organizationId',m.org_id,'principalId',m.principal_id,
 'displayName',u.email,'email',u.email,'status',m.status,'joinedAt',m.joined_at,
 'orgGrants',jsonb_build_object('isOrgOwner',m.principal_id=o.owner_id,'manageOrgSettings',m.principal_id=o.owner_id,
 'manageOrgDirectory',m.principal_id=o.owner_id,'createGroups',m.can_create_groups or m.principal_id=o.owner_id,'manageRetentionFloor',m.principal_id=o.owner_id)) order by m.joined_at),'[]'::jsonb)
 into roster from tw_identity.memberships m join auth.users u on u.id=m.principal_id where m.org_id=p_org and (o.owner_id=p_actor or m.principal_id=p_actor);
 return jsonb_build_object('organizationId',o.id,'displayName',o.name,'status',o.status,'ownerPrincipalId',o.owner_id,
 'createdAt',o.created_at,'updatedAt',o.updated_at,'accentColor','#2563eb','accentColorDark','#60a5fa','logoInitials',upper(left(o.name,2)),
 'memberships',roster,'authPolicy',jsonb_build_object('allowNativeTala',true,'approvedExternalProviders','[]'::jsonb),
 'retentionFloor',jsonb_build_object('minimumInputFileRetentionDays',0,'minimumOutputFileRetentionDays',0,'minimumRecordRetentionDays',0,'defaultDisposalMode','keep_manual','noticeGraceDays',30,'requireTwoStepDisposalApproval',true,'updatedAt',o.updated_at,'updatedByPrincipalId',o.owner_id));
end $$;
create function tw_identity.list_orgs() returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 return coalesce((select jsonb_agg(tw_identity.org_projection(q.org_id,a) order by q.org_id) from
 (select m.org_id from tw_identity.memberships m join tw_identity.organizations o on o.id=m.org_id where m.principal_id=a and m.status='active' and o.status='active' order by m.org_id limit 100) q),'[]'::jsonb);
end $$;
create function tw_identity.create_org(p_name text) returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); oid uuid;
begin
 perform tw_identity.bootstrap();
 if p_name is null or length(btrim(p_name)) not between 1 and 120 then raise exception 'Invalid name' using errcode='22023'; end if;
 insert into tw_identity.organizations(name,owner_id) values(btrim(p_name),a) returning id into oid;
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(oid,a,true);
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,oid,'organization_created',oid);
 return tw_identity.org_projection(oid,a);
end $$;
create function tw_identity.org_detail(p_org uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); o jsonb; owns boolean; creates boolean;
begin
 o:=tw_identity.org_projection(p_org,a); owns:=(o->>'ownerPrincipalId')=a::text;
 select can_create_groups into creates from tw_identity.memberships where org_id=p_org and principal_id=a;
 return jsonb_build_object('organization',o,'permissions',jsonb_build_object('isActiveOwner',owns,'canManageOrgSettings',owns,'canManageDirectory',owns,'canCreateGroups',owns or creates,'canManageRetentionFloor',owns));
end $$;
create function tw_identity.invite(p_org uuid,p_email text,p_create boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); e text:=lower(btrim(p_email)); iid uuid;
begin
 perform tw_identity.require_owner(p_org,a);
 if e is null or length(e) not between 3 and 254 or e !~ '^[^[:space:]@]+@[^[:space:]@]+$' then raise exception 'Invalid email' using errcode='22023'; end if;
 if exists(select 1 from tw_identity.memberships m join auth.users u on u.id=m.principal_id where m.org_id=p_org and m.status='active' and lower(u.email)=e) then raise exception 'Already a member' using errcode='23505'; end if;
 update tw_identity.invitations set revoked_at=now() where org_id=p_org and invited_email=e and accepted_at is null and revoked_at is null and expires_at<=now();
 insert into tw_identity.invitations(org_id,invited_email,invited_by,can_create_groups) values(p_org,e,a,coalesce(p_create,false)) returning id into iid;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'invitation_created',iid);
 return jsonb_build_object('invitationId',iid,'status','pending');
end $$;
create function tw_identity.list_invites() returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); e text;
begin
 select lower(email) into e from auth.users where id=a;
 return coalesce((select jsonb_agg(jsonb_build_object('invitationId',q.id,'organizationId',q.org_id,'organizationName',q.name,'expiresAt',q.expires_at) order by q.expires_at)
 from (select i.id,i.org_id,o.name,i.expires_at from tw_identity.invitations i join tw_identity.organizations o on o.id=i.org_id where i.invited_email=e and i.accepted_at is null and i.revoked_at is null and i.expires_at>now() and o.status='active' limit 100) q),'[]'::jsonb);
end $$;
create function tw_identity.accept_invite(p_invite uuid) returns jsonb language plpgsql security definer set search_path='' as $$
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
 -- Revoked group grants never revive on rejoining.
 delete from tw_identity.group_grants where org_id=v.org_id and principal_id=a and exists(select 1 from tw_identity.memberships m where m.org_id=v.org_id and m.principal_id=a and m.status='revoked');
 insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values(v.org_id,a,v.can_create_groups)
 on conflict(org_id,principal_id) do update set status='active',can_create_groups=excluded.can_create_groups,joined_at=now()
 where tw_identity.memberships.status='revoked';
 update tw_identity.invitations set accepted_by=a,accepted_at=now() where id=v.id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,v.org_id,'invitation_accepted',v.id);
 return tw_identity.org_projection(v.org_id,a);
end $$;
create function tw_identity.revoke_member(p_org uuid,p_target uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 perform tw_identity.require_owner(p_org,a);
 if a=p_target or exists(select 1 from tw_identity.groups where org_id=p_org and owner_id=p_target) then raise exception 'Transfer ownership first' using errcode='22023'; end if;
 delete from tw_identity.group_grants where org_id=p_org and principal_id=p_target;
 update tw_identity.memberships set status='revoked',can_create_groups=false where org_id=p_org and principal_id=p_target and status='active';
 if not found then raise exception 'Member unavailable' using errcode='42501'; end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'membership_revoked',p_target);
 return tw_identity.org_projection(p_org,a);
end $$;
-- Explicit group permission predicate. No org owner implicit case access.
create function tw_identity.has_group_grant(p_org uuid,p_group uuid,p_preset text[]) returns boolean language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 return tw_identity.member_of(p_org,a) and exists(select 1 from tw_identity.group_grants g where g.org_id=p_org and g.group_id=p_group and g.principal_id=a and g.preset=any(p_preset));
end $$;
create function tw_identity.check_challenge_secret(p_proof text) returns void language plpgsql security definer set search_path='' as $$
begin
 if p_proof is null or p_proof !~ '^[0-9a-f]{64}$' or not exists(select 1 from tw_identity.challenge_config where singleton and secret_hash=sha256(convert_to(p_proof,'UTF8'))) then raise exception 'Unavailable' using errcode='42501'; end if;
end $$;
create function tw_identity.issue_challenge(p_proof text,p_kid text) returns jsonb language plpgsql security definer set search_path='' as $$
declare c tw_identity.challenges%rowtype;
begin
 perform tw_identity.check_challenge_secret(p_proof);
 if p_kid is null or length(p_kid) not between 1 and 80 then raise exception 'Invalid request' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(88734120);
 delete from tw_identity.challenges where expires_at<=now();
 if (select count(*) from tw_identity.challenges)>=5000 then raise exception 'Unavailable' using errcode='40001'; end if;
 insert into tw_identity.challenges(kid) values(p_kid) returning * into c;
 return jsonb_build_object('challenge',c.id,'expiresAt',c.expires_at);
end $$;
create function tw_identity.consume_challenge(p_proof text,p_id uuid,p_kid text) returns boolean language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.check_challenge_secret(p_proof);
 delete from tw_identity.challenges where id=p_id and kid=p_kid and expires_at>now();
 return found;
end $$;
-- Private functions are not exposed through PostgREST. Grant only specific entry points.
revoke all on all functions in schema tw_identity from public, anon, authenticated;
grant usage on schema tw_identity to authenticated, anon;
grant execute on function tw_identity.bootstrap(),tw_identity.list_orgs(),tw_identity.create_org(text),tw_identity.org_detail(uuid),tw_identity.invite(uuid,text,boolean),tw_identity.list_invites(),tw_identity.accept_invite(uuid),tw_identity.revoke_member(uuid,uuid) to authenticated;
grant execute on function tw_identity.issue_challenge(text,text),tw_identity.consume_challenge(text,uuid,text) to anon;
create function public.tw_c2_version() returns text language sql stable security invoker set search_path='' as $$ select 'c2.1'::text $$;
create function public.tw_c2_session() returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.bootstrap() $$;
create function public.tw_c2_orgs() returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.list_orgs() $$;
create function public.tw_c2_create_org(p_name text) returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.create_org(p_name) $$;
create function public.tw_c2_org_detail(p_org uuid) returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.org_detail(p_org) $$;
create function public.tw_c2_invite(p_org uuid,p_email text,p_create boolean) returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.invite(p_org,p_email,p_create) $$;
create function public.tw_c2_invites() returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.list_invites() $$;
create function public.tw_c2_accept_invite(p_invite uuid) returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.accept_invite(p_invite) $$;
create function public.tw_c2_revoke_member(p_org uuid,p_target uuid) returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.revoke_member(p_org,p_target) $$;
create function public.tw_c2_issue_challenge(p_proof text,p_kid text) returns jsonb language sql security invoker set search_path='' as $$ select tw_identity.issue_challenge(p_proof,p_kid) $$;
create function public.tw_c2_consume_challenge(p_proof text,p_id uuid,p_kid text) returns boolean language sql security invoker set search_path='' as $$ select tw_identity.consume_challenge(p_proof,p_id,p_kid) $$;
revoke all on function public.tw_c2_version(),public.tw_c2_session(),public.tw_c2_orgs(),public.tw_c2_create_org(text),public.tw_c2_org_detail(uuid),public.tw_c2_invite(uuid,text,boolean),public.tw_c2_invites(),public.tw_c2_accept_invite(uuid),public.tw_c2_revoke_member(uuid,uuid),public.tw_c2_issue_challenge(text,text),public.tw_c2_consume_challenge(text,uuid,text) from public, anon, authenticated;
grant execute on function public.tw_c2_version() to anon,authenticated;
grant execute on function public.tw_c2_session(),public.tw_c2_orgs(),public.tw_c2_create_org(text),public.tw_c2_org_detail(uuid),public.tw_c2_invite(uuid,text,boolean),public.tw_c2_invites(),public.tw_c2_accept_invite(uuid),public.tw_c2_revoke_member(uuid,uuid) to authenticated;
grant execute on function public.tw_c2_issue_challenge(text,text),public.tw_c2_consume_challenge(text,uuid,text) to anon;
do $verify$
begin
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relrowsecurity) <> 10 then raise exception 'RLS assertion failed'; end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and (has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) then raise exception 'Direct table grant assertion failed'; end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'tw_c2_%' and p.prosecdef) then raise exception 'Public definer assertion failed'; end if;
end $verify$;
commit;
