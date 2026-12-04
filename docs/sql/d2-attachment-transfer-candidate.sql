-- Candidate only. Apply after D2.2 in a disposable database. No grants to app roles.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled)
 then raise exception 'D2 transfer requires disabled intake, processing, planning and reservation gates';end if;
end $$;
alter table tw_identity.data_intake_gate add column attachment_transfers_enabled boolean not null default false;
create table tw_identity.attachment_transfer_attempts(
 reservation_id uuid primary key references tw_identity.attachment_reservations(id),
 attempt_id uuid not null unique default gen_random_uuid(),draft_revision integer not null check(draft_revision>0),
 state text not null default 'claimed' check(state in ('claimed','stored','committed')),
 generation text check(length(generation) between 1 and 512),claimed_at timestamptz not null default now(),
 stored_at timestamptz,committed_at timestamptz,
 check((state='claimed' and generation is null and stored_at is null and committed_at is null) or
 (state='stored' and generation is not null and stored_at is not null and committed_at is null) or
 (state='committed' and generation is not null and stored_at is not null and committed_at is not null))
);
create table tw_identity.committed_attachments(
 id uuid primary key default gen_random_uuid(),reservation_id uuid not null unique references tw_identity.attachment_reservations(id),
 committed_at timestamptz not null default now()
);
alter table tw_identity.attachment_transfer_attempts enable row level security;
alter table tw_identity.committed_attachments enable row level security;
revoke all on tw_identity.attachment_transfer_attempts,tw_identity.committed_attachments from public,anon,authenticated;
-- Same locks as reserve; recheck current actor, rule, scope, destination and draft revision at commit.
create function tw_identity.attachment_transfer_context(p_res uuid,p_revision integer) returns tw_identity.attachment_reservations
language plpgsql security definer set search_path='' as $$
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
 select * into d from tw_identity.data_submissions where id=r.submission_id and applicant_id=a and org_id=r.org_id and group_id=r.group_id and status='draft' for update;
 if not found or not tw_identity.native_applicant_eligible(r.org_id,r.group_id) then raise exception 'Access denied' using errcode='42501';end if;
 if p_revision is null or d.revision<>p_revision or d.rule_version<>r.rule_version or r.rule_version<>(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id) then raise exception 'Revision conflict' using errcode='40001';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version and destination_id=r.destination_id;
 if not found or not exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots) then raise exception 'File rules unavailable' using errcode='42501';end if;
 select quota_bytes into q from tw_identity.attachment_destinations where id=r.destination_id and org_id=r.org_id and group_id=r.group_id and mode=v.mode and enabled and verified_at is not null for update;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 select coalesce(sum(expected_bytes),0) into used from tw_identity.attachment_reservations where destination_id=r.destination_id;
 if used>q or r.expires_at<=clock_timestamp() then raise exception 'Reservation unavailable' using errcode='40001';end if;
 return r;
end $$;
create function tw_identity.claim_attachment_transfer(p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
begin
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 insert into tw_identity.attachment_transfer_attempts(reservation_id,draft_revision) values(r.id,p_revision) on conflict(reservation_id) do nothing returning * into t;
 if not found then raise exception 'Transfer already claimed; reconcile before retry' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'destinationId',r.destination_id,'draftRevision',p_revision,'attemptId',t.attempt_id,'objectId',r.object_id,'expectedBytes',r.expected_bytes,'expectedSha256',r.expected_sha256,'expectedMime',r.expected_mime,'allowedMimeTypes',jsonb_build_array(r.expected_mime),'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint);
end $$;
-- Record a known immutable generation even after eligibility or expiry changed.
-- This is a service-only reconciliation fact, not an authorization or a commit.
create function tw_identity.record_attachment_stored(p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns void
language plpgsql security definer set search_path='' as $$
begin
 if p_generation is null or length(p_generation) not between 1 and 512 or p_generation ~ '[^A-Za-z0-9._-]' then raise exception 'Invalid generation' using errcode='22023';end if;
 update tw_identity.attachment_transfer_attempts t set state='stored',generation=p_generation,stored_at=clock_timestamp()
 from tw_identity.attachment_reservations r where t.reservation_id=p_res and t.attempt_id=p_attempt and r.id=t.reservation_id and r.object_id=p_object and t.state='claimed';
 if not found and not exists(select 1 from tw_identity.attachment_transfer_attempts t join tw_identity.attachment_reservations r on r.id=t.reservation_id where t.reservation_id=p_res and t.attempt_id=p_attempt and r.object_id=p_object and t.generation=p_generation and t.state in ('stored','committed')) then raise exception 'Unknown transfer' using errcode='40001';end if;
end $$;
create function tw_identity.commit_verified_attachment(p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype; c tw_identity.committed_attachments%rowtype;
begin
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id and attempt_id=p_attempt and draft_revision=p_revision and state='stored' for update;
 if not found or p_object is distinct from r.object_id or p_generation is distinct from t.generation or p_bytes is distinct from r.expected_bytes or p_sha256 is distinct from r.expected_sha256 or p_mime is distinct from r.expected_mime then raise exception 'Verification mismatch' using errcode='42501';end if;
 -- Trusted service evidence only, never a browser-supplied clean flag.
 insert into tw_identity.committed_attachments(reservation_id) values(r.id) returning * into c;
 update tw_identity.attachment_transfer_attempts set state='committed',committed_at=clock_timestamp() where reservation_id=r.id;
 update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=r.submission_id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(r.applicant_id,r.org_id,'attachment_committed',r.submission_id);
 return jsonb_build_object('attachmentId',c.id,'submissionId',r.submission_id,'slotId',r.slot_id,'revision',p_revision+1,'bytes',r.expected_bytes,'mime',r.expected_mime);
end $$;
revoke all on function tw_identity.attachment_transfer_context(uuid,integer),tw_identity.claim_attachment_transfer(uuid,integer),tw_identity.record_attachment_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text) from public,anon,authenticated;
-- No public wrappers or service grants yet. Reservations remain charged once, even after commit;
-- expired/uncertain attempts are not freed. Cleanup/reconciliation and committed reads are next.
-- Preserve the service-only boundary; no service or application role receives grants.
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.attachment_transfer_attempts,tw_identity.committed_attachments from service_role';
  execute 'revoke all on function tw_identity.attachment_transfer_context(uuid,integer),tw_identity.claim_attachment_transfer(uuid,integer),tw_identity.record_attachment_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text) from service_role';
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('attachment_transfer_context','claim_attachment_transfer','record_attachment_stored','commit_verified_attachment') and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D2 transfer service role boundary failed';end if;
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('attachment_transfer_context','claim_attachment_transfer','record_attachment_stored','commit_verified_attachment'))<>4
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('attachment_transfer_context','claim_attachment_transfer','record_attachment_stored','commit_verified_attachment'))
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('attachment_transfer_context','claim_attachment_transfer','record_attachment_stored','commit_verified_attachment')
  and (not p.prosecdef or has_function_privilege('anon',p.oid,'EXECUTE') or has_function_privilege('authenticated',p.oid,'EXECUTE')))
 then raise exception 'D2 transfer function boundary failed';end if;
 if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('attachment_transfer_attempts','committed_attachments'))<>2
 or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and (not c.relrowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
 then raise exception 'D2 transfer private table boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled)
 then raise exception 'D2 transfer gates must remain disabled';end if;
end $$;
commit;
