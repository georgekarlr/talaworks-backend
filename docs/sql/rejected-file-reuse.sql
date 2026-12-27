-- After rejected-stage-retry. References never create provider objects, transfer
-- receipts, reservations or additional storage charges.
set local lock_timeout='4s';
create table tw_identity.file_links_v1(
 org_id uuid not null,submission_id uuid not null references tw_identity.data_submissions(id),
 reservation_id uuid not null references tw_identity.attachment_reservations(id),
 detached_at timestamptz, primary key(submission_id,reservation_id)
);
create index file_links_source_v1 on tw_identity.file_links_v1(reservation_id);
create table tw_identity.rejected_retention_v1(
 org_id uuid not null,group_id uuid not null,days integer not null check(days between 1 and 3650),
 enabled_at timestamptz not null default clock_timestamp(), changed_by uuid not null,
 primary key(org_id,group_id),foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
alter table tw_identity.document_edits_v1 add column linked_submission uuid references tw_identity.data_submissions(id),
 add column retention boolean not null default false;
drop index tw_identity.document_edits_switch_v1;
create unique index document_edits_switch_v1 on tw_identity.document_edits_v1(old_id)
 where switched_at is not null and linked_submission is null;
create unique index document_link_switch_v1 on tw_identity.document_edits_v1(old_id,linked_submission)
 where switched_at is not null and linked_submission is not null;
alter table tw_identity.document_edits_v1 add column last_claimed_at timestamptz;
create index rejected_pending_v1 on tw_identity.document_edits_v1(last_claimed_at) where retention and observed_at is null;
alter table tw_identity.file_links_v1 enable row level security;
alter table tw_identity.rejected_retention_v1 enable row level security;
revoke all on tw_identity.file_links_v1,tw_identity.rejected_retention_v1 from public,anon,authenticated,service_role;

create function pg_temp.tw_patch(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Review predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;
do $ledger$
declare t text;
begin
 if to_regprocedure('tw_identity.account_database_quota_v1()') is null then return;end if;
 foreach t in array array['account_database_quota_v1','database_quota_scope_v1'] loop
  perform pg_temp.tw_patch(t,$a$'stage_visits_v1','case_messages_v1'$a$,$b$'file_links_v1','rejected_retention_v1','stage_visits_v1','case_messages_v1'$b$);
 end loop;
 foreach t in array array['file_links_v1','rejected_retention_v1'] loop
  execute format('create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.%I for each row execute function tw_identity.account_database_quota_v1()',t);
  execute format('create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.%I for each statement execute function tw_identity.deny_unmetered_database_truncate_v1()',t);
 end loop;
end $ledger$;

-- Existing read and count validators see one logical receipt. Only the real
-- reservation is writable and only its own storage attempt can release space.
create function tw_identity.receipt_files_v1(sid uuid)
 returns setof tw_identity.attachment_reservations language sql stable set search_path='' as $$
 select x.* from tw_identity.attachment_reservations x where x.submission_id=sid
 union all
 select (jsonb_populate_record(x,jsonb_build_object('submission_id',s.id,'rule_version',s.rule_version))).*
 from tw_identity.file_links_v1 l join tw_identity.data_submissions s on s.id=l.submission_id and s.org_id=l.org_id
 join tw_identity.attachment_reservations x on x.id=l.reservation_id and x.org_id=s.org_id and x.group_id=s.group_id
  and x.applicant_id=s.applicant_id and x.submission_id<>s.id
 where l.submission_id=sid and l.detached_at is null and s.status in ('draft','submitted')
  and x.released_at is null and x.cleanup_requested_at is null
$$;

create function tw_identity.reusable_files_v1(s tw_identity.data_submissions,slots jsonb)
 returns table(reservation uuid,attachment uuid,slot uuid,bytes bigint,mime text)
 language sql stable set search_path='' as $$
 select x.id,c.id,x.slot_id,x.expected_bytes,x.expected_mime
 from tw_identity.data_submissions old
 join tw_identity.data_case_workflow w on w.submission_id=old.id and w.decision='rejected'
 join lateral tw_identity.receipt_files_v1(old.id) x on x.applicant_id=s.applicant_id
 join tw_identity.committed_attachments c on c.reservation_id=x.id
 join tw_identity.storage_attempts_v2 b on b.applicant_reservation_id=x.id and b.mode='talaworks_managed'
  and b.published_at is not null and b.cleaned_at is null and b.recovery_frozen_at is null
 join tw_identity.attachment_rule_versions v on v.org_id=s.org_id and v.group_id=s.group_id
  and v.rule_version=s.rule_version and v.destination_id=x.destination_id and v.mode=b.mode
 join tw_identity.attachment_destinations d on d.id=v.destination_id and d.enabled and d.verified_at is not null
 cross join lateral jsonb_array_elements($2) f
 where old.id=s.retry_of and old.org_id=s.org_id and old.group_id=s.group_id and old.applicant_id=s.applicant_id
 and s.status='draft' and old.status='submitted' and x.released_at is null and x.cleanup_requested_at is null
 and x.org_id=s.org_id and x.group_id=s.group_id and x.slot_id=(f->>'slotId')::uuid
 and f->'allowedMimeTypes' ? x.expected_mime and x.expected_bytes<=coalesce((f->>'maxBytes')::bigint,10485760)
 and not exists(select from tw_identity.file_links_v1 l where l.submission_id=s.id and l.reservation_id=x.id and l.detached_at is null)
 and (select count(*) from tw_identity.receipt_files_v1(s.id) r where r.slot_id=x.slot_id and r.released_at is null)
  <coalesce((f->>'maxFiles')::bigint,100)
$$;

create function tw_identity.link_file_v1(s tw_identity.data_submissions,slots jsonb,att uuid,unlink boolean)
 returns void language plpgsql set search_path='' as $$
declare res uuid;
begin
 if s.status<>'draft' or s.retry_of is null or s.applicant_id is distinct from tw_identity.actor() or att is null
  then raise exception 'Unavailable' using errcode='42501';end if;
 if unlink then
  update tw_identity.file_links_v1 l set detached_at=clock_timestamp() from tw_identity.committed_attachments c
   where c.id=att and l.reservation_id=c.reservation_id and l.submission_id=s.id and l.detached_at is null;
  if not found then raise exception 'Already detached' using errcode='40001';end if;
 else
  select reservation into strict res from tw_identity.reusable_files_v1(s,slots) where attachment=att;
  perform from tw_identity.attachment_reservations where id=res and released_at is null and cleanup_requested_at is null for update;
  if not found then raise exception 'File unavailable' using errcode='40001';end if;
  insert into tw_identity.file_links_v1(org_id,submission_id,reservation_id) values(s.org_id,s.id,res)
   on conflict(submission_id,reservation_id) do update set detached_at=null;
 end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(s.applicant_id,s.org_id,
  case when unlink then 'reused_file_detached' else 'file_reused' end,s.id);
end $$;
revoke all on function tw_identity.receipt_files_v1(uuid),tw_identity.reusable_files_v1(tw_identity.data_submissions,jsonb),
 tw_identity.link_file_v1(tw_identity.data_submissions,jsonb,uuid,boolean) from public,anon,authenticated,service_role;

select pg_temp.tw_patch('my_attachment_readiness',$old$from tw_identity.attachment_reservations x$old$,$new$from tw_identity.receipt_files_v1(r.id) x$new$);

select pg_temp.tw_patch('my_attachment_page',$old$from tw_identity.attachment_reservations x$old$,$new$from tw_identity.receipt_files_v1(r.id) x$new$);

select pg_temp.tw_patch('my_attachment_status',$old$from tw_identity.attachment_reservations x$old$,$new$from tw_identity.receipt_files_v1(r.id) x$new$);

select pg_temp.tw_patch('submitted_attachment_page',$old$from tw_identity.attachment_reservations x$old$,$new$from tw_identity.receipt_files_v1(r.id) x$new$);

select pg_temp.tw_patch('submitted_attachment_list',$old$from tw_identity.attachment_reservations x$old$,$new$from tw_identity.receipt_files_v1(r.id) x$new$);

select pg_temp.tw_patch('service_attachment_read_target',$old$from tw_identity.attachment_reservations x$old$,$new$from tw_identity.receipt_files_v1(r.id) x$new$);

select pg_temp.tw_patch('require_committed_file_slots',$old$from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts$old$,$new$from tw_identity.receipt_files_v1(r.id) x left join tw_identity.attachment_transfer_attempts$new$);

select pg_temp.tw_patch('require_committed_file_slots',$old$from tw_identity.attachment_reservations x join tw_identity.committed_attachments$old$,$new$from tw_identity.receipt_files_v1(r.id) x join tw_identity.committed_attachments$new$);

select pg_temp.tw_patch('flow_walk_v1',$old$from tw_identity.attachment_reservations x
      join$old$,$new$from tw_identity.receipt_files_v1(sid) x
      join$new$);

select pg_temp.tw_patch('flow_walk_v1',$old$from tw_identity.attachment_reservations x where x.submission_id=sid and x.slot_id=slot$old$,$new$from tw_identity.receipt_files_v1(sid) x where x.submission_id=sid and x.slot_id=slot$new$);

select pg_temp.tw_patch('flow_walk_v1',$old$from tw_identity.attachment_reservations x where x.submission_id=sid and x.released_at is null$old$,$new$from tw_identity.receipt_files_v1(sid) x where x.submission_id=sid and x.released_at is null$new$);

select pg_temp.tw_patch('flow_command_v1',$old$from tw_identity.attachment_reservations x
        join tw_identity.committed_attachments$old$,$new$from tw_identity.receipt_files_v1(sid) x
        join tw_identity.committed_attachments$new$);

select pg_temp.tw_patch('flow_command_v1',$old$from tw_identity.attachment_reservations x join tw_identity.committed_attachments$old$,$new$from tw_identity.receipt_files_v1(sid) x join tw_identity.committed_attachments$new$);

select pg_temp.tw_patch('reserve_attachment',$old$from tw_identity.attachment_reservations where submission_id=p_submission and slot_id=p_slot$old$,$new$from tw_identity.receipt_files_v1(p_submission) where submission_id=p_submission and slot_id=p_slot$new$);

select pg_temp.tw_patch('flow_command_v1',$old$'contribution','retries']$old$,$new$'contribution','retries','fileLinks','reuseAttachment','unlinkAttachment']$new$);

select pg_temp.tw_patch('flow_command_v1',$old$if cmd in ('save','advance') then$old$,$new$if p_input ?| array['reuseAttachment','unlinkAttachment'] and
   (cmd<>'save' or p_input ?& array['reuseAttachment','unlinkAttachment']) then
   raise exception 'Invalid attachment command' using errcode='22023';end if;
 if cmd in ('save','advance') then$new$);

select pg_temp.tw_patch('flow_command_v1',$old$progress:=tw_identity.flow_walk_v1(v.interactive_definition,sid,p_input->'answers',screen,cmd='advance');$old$,$new$if p_input ? 'unlinkAttachment' then
   perform tw_identity.link_file_v1(r,progress->'slots',(p_input->>'unlinkAttachment')::uuid,true);end if;
  progress:=tw_identity.flow_walk_v1(v.interactive_definition,sid,p_input->'answers',screen,cmd='advance');
  if p_input ? 'reuseAttachment' then
   perform tw_identity.link_file_v1(r,progress->'slots',(p_input->>'reuseAttachment')::uuid,false);end if;$new$);

select pg_temp.tw_patch('flow_command_v1',$old$progress:=progress-'contributions';$old$,$new$progress:=progress-'contributions';
 if r.status='draft' and r.applicant_id=a and r.retry_of is not null and p_input->'fileLinks'='true'::jsonb then
  progress:=progress||jsonb_build_object('reusable',coalesce((
   select jsonb_agg(jsonb_build_object('attachmentId',d.attachment,'slotId',d.slot,'bytes',d.bytes,'mime',d.mime)
    order by d.attachment) from (select * from tw_identity.reusable_files_v1(r,progress->'slots') order by attachment limit 100) d),'[]'),
   'linked',coalesce((select jsonb_agg(c.id) from tw_identity.file_links_v1 l join tw_identity.committed_attachments c
    on c.reservation_id=l.reservation_id where l.submission_id=sid and l.detached_at is null),'[]'));
 end if;$new$);

select pg_temp.tw_patch('group_dashboard_v1',$old$elsif cmd='storage' then$old$,$new$elsif cmd='storage' and p_input->>'mode'='retention' then
  if not exists(select from tw_identity.organizations where id=o and owner_id=a and status='active')
    or jsonb_typeof(p_input->'days') is distinct from 'number' or (p_input->>'days') !~ '^[0-9]{1,4}$'
    or (p_input->>'days')::int not between 0 and 3650
    then raise exception 'Invalid retention setting' using errcode='42501';end if;
  if (p_input->>'days')::int=0 then
   delete from tw_identity.rejected_retention_v1 where org_id=o and group_id=g;
  else
   insert into tw_identity.rejected_retention_v1(org_id,group_id,days,changed_by) values(o,g,(p_input->>'days')::int,a)
    on conflict(org_id,group_id) do update set days=excluded.days,changed_by=excluded.changed_by;
  end if;
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,target_id,event,group_revision) values(a,o,g,'rejected_retention_changed',rev);
 elsif cmd='storage' then$new$);

select pg_temp.tw_patch('group_dashboard_v1',$old$then jsonb_build_object('shared',exists$old$,$new$then jsonb_build_object('retentionDays',coalesce((select days from tw_identity.rejected_retention_v1 where org_id=o and group_id=g),0),'shared',exists$new$);

select pg_temp.tw_patch('edit_intent_v1',$old$join tw_identity.attachment_reservations x on x.id=j.old_id$old$,$new$join tw_identity.receipt_files_v1(s.id) x on x.id=j.old_id and (j.linked_submission is null or j.linked_submission=s.id)$new$);

select pg_temp.tw_patch('document_edit_rpc_v1',$old$select r.* into x from tw_identity.attachment_reservations r$old$,$new$if cmd='resume' and exists(select from tw_identity.document_edits_v1 e
  where e.linked_submission=s.id and e.actor_id=uid and e.original=att and e.switched_at is not null and e.revision+1=rev)
  then return jsonb_build_object('status','released');end if;
 select r.* into x from tw_identity.receipt_files_v1(s.id) r$new$);

select pg_temp.tw_patch('document_edit_rpc_v1',$old$pending:=cmd in ('resume','finish');$old$,$new$if cmd in ('remove','resume','finish') and exists(select from tw_identity.file_links_v1 l
   where l.submission_id=s.id and l.reservation_id=x.id and l.detached_at is null)
  then raise exception 'Detach this reference instead' using errcode='42501';end if;
 pending:=cmd in ('resume','finish');$new$);

select pg_temp.tw_patch('document_edit_rpc_v1',$old$e.old_id=x.id and e.actor_id=uid and e.revision=rev$old$,$new$e.old_id=x.id and e.actor_id=uid and e.revision=rev
    and (e.linked_submission is null or e.linked_submission=s.id)$new$);

select pg_temp.tw_patch('document_edit_rpc_v1',$old$where e.old_id=x.id and e.switched_at is null and e.created_at$old$,$new$where e.old_id=x.id and (e.linked_submission is null or e.linked_submission=s.id) and e.switched_at is null and e.created_at$new$);

select pg_temp.tw_patch('document_edit_rpc_v1',$old$insert into tw_identity.document_edits_v1(old_id,original,actor_id,revision,operation) values(x.id,att,uid,rev,cmd)$old$,$new$insert into tw_identity.document_edits_v1(old_id,original,actor_id,revision,operation,linked_submission)
   values(x.id,att,uid,rev,cmd,(select l.submission_id from tw_identity.file_links_v1 l
    where l.submission_id=s.id and l.reservation_id=x.id and l.detached_at is null))$new$);

select pg_temp.tw_patch('switch_document_v1',$old$update tw_identity.attachment_reservations set cleanup_key=k$old$,$new$if j.linked_submission is not null then
  if j.linked_submission<>sid or op<>'replace' then raise exception 'Reference mismatch' using errcode='42501';end if;
  update tw_identity.file_links_v1 set detached_at=clock_timestamp()
   where submission_id=sid and reservation_id=j.old_id and detached_at is null;
  if not found then raise exception 'File changed' using errcode='40001';end if;
  update tw_identity.document_edits_v1 set switched_at=clock_timestamp() where id=k;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(s.applicant_id,s.org_id,'reused_file_replaced',s.id);
  return;
 end if;
 update tw_identity.attachment_reservations set cleanup_key=k$new$);

select pg_temp.tw_patch('flow_command_v1',$old$y.submission_id=x.submission_id
    join tw_identity.committed_attachments c on c.reservation_id=y.id
    where j.original=f::uuid and x.submission_id=sid and j.actor_id=a and j.operation='replace' and j.observed_at=x.released_at$old$,$new$y.submission_id=sid
    join tw_identity.committed_attachments c on c.reservation_id=y.id
    where j.original=f::uuid and j.actor_id=a and j.operation='replace'
     and ((j.linked_submission=sid and j.switched_at is not null) or
      (j.linked_submission is null and x.submission_id=sid and j.observed_at=x.released_at))$new$);

-- A live reference is an independent veto, including on legacy cleanup paths.
create function tw_identity.file_last_unused_v1(res uuid) returns timestamptz
 language sql stable set search_path='' as $$
 select coalesce(max(case when l.detached_at is not null then l.detached_at
  when s.status='discarded' then coalesce(s.updated_at,'infinity')
  when s.status='submitted' and w.decision='rejected' then coalesce(w.closed_at,s.updated_at,'infinity')
  else 'infinity'::timestamptz end),'-infinity')
 from tw_identity.file_links_v1 l join tw_identity.data_submissions s on s.id=l.submission_id
 left join tw_identity.data_case_workflow w on w.submission_id=s.id where l.reservation_id=res
$$;
create function tw_identity.guard_file_links_v1() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tw_identity.file_last_unused_v1(old.id)='infinity' then
  raise exception 'File in use' using errcode='40001';end if;
 return new;
end $$;
create trigger protect_file_links_v1 before update of cleanup_requested_at,released_at on tw_identity.attachment_reservations
 for each row when (new.cleanup_requested_at is not null or new.released_at is not null)
 execute function tw_identity.guard_file_links_v1();

create function tw_identity.retention_due_v1(res uuid) returns boolean language sql stable set search_path='' as $$
 select exists(select from tw_identity.attachment_reservations x
 join tw_identity.rejected_retention_v1 p on p.org_id=x.org_id and p.group_id=x.group_id
 join tw_identity.data_submissions s on s.id=x.submission_id and s.applicant_id=x.applicant_id
  and s.org_id=x.org_id and s.group_id=x.group_id and s.status='submitted'
 join tw_identity.data_case_workflow w on w.submission_id=s.id and w.decision='rejected'
 where x.id=res and x.cleanup_requested_at is null and x.released_at is null
 and greatest(p.enabled_at,coalesce(w.closed_at,s.updated_at,'infinity'),tw_identity.file_last_unused_v1(x.id))
  <=statement_timestamp()-p.days*interval '24 hours')
$$;
revoke all on function tw_identity.file_last_unused_v1(uuid),tw_identity.guard_file_links_v1(),tw_identity.retention_due_v1(uuid)
 from public,anon,authenticated,service_role;

-- Cron only. Separate proof domain, expiring nonce, no caller-provided object paths.
create function public.tw_rejected_cleanup_v1(p_body text, p_mac text)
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
   where e.retention and e.observed_at is null and e.last_claimed_at<now()-interval '15 minutes'
   order by e.last_claimed_at limit 1;
  pending:=found;
  if not pending then
   select r.id into res from tw_identity.rejected_retention_v1 p
    join tw_identity.attachment_reservations r on r.org_id=p.org_id and r.group_id=p.group_id
    join tw_identity.organizations o on o.id=r.org_id and o.status='active'
    join tw_identity.storage_attempts_v2 b on b.applicant_reservation_id=r.id and b.actor_id=r.applicant_id
     and b.mode='talaworks_managed' and b.phase='stored' and b.published_at is not null and b.generation is not null
     and b.cleaned_at is null and b.recovery_frozen_at is null
    where r.cleanup_requested_at is null and r.released_at is null and tw_identity.retention_due_v1(r.id)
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
 if a.mode is distinct from 'talaworks_managed' or tw_identity.file_last_unused_v1(res)='infinity'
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
end $function$
;
revoke all on function public.tw_rejected_cleanup_v1(text,text) from public,authenticated,service_role;
grant execute on function public.tw_rejected_cleanup_v1(text,text) to anon;
drop function pg_temp.tw_patch(text,text,text);
notify pgrst,'reload schema';
