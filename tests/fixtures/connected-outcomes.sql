create role authenticated;create role service_role;create role anon;
create schema tw_identity;create schema tw_billing_private;
create table tw_identity.organizations(id uuid,status text);
create table tw_identity.groups(org_id uuid,id uuid,status text,owner_id uuid,name text,revision int default 1,primary key(org_id,id));
create table tw_identity.group_grants(org_id uuid,group_id uuid,principal_id uuid,preset text);
create table tw_identity.intake_rule_versions(org_id uuid,group_id uuid,version int,metadata_fields jsonb,repeat_policy text default 'after_closure',primary key(org_id,group_id,version));
create table tw_identity.form_design_v1(org_id uuid,group_id uuid,revision int,definition jsonb);
create table tw_identity.attachment_rule_versions(org_id uuid,group_id uuid,rule_version int,slots jsonb,mode text,destination_id uuid);
create table tw_identity.attachment_destinations(org_id uuid,group_id uuid,id uuid,mode text,enabled boolean,verified_at timestamptz);
create table tw_identity.group_attachment_plans(org_id uuid,group_id uuid,mode text,slots jsonb,destination_id uuid);
create table tw_identity.attachment_reservations(id uuid,submission_id uuid,slot_id uuid,released_at timestamptz,cleanup_requested_at timestamptz);
create table tw_identity.committed_attachments(reservation_id uuid);
create table tw_identity.data_case_workflow(submission_id uuid primary key,state text,decision text,closed_at timestamptz,constraint data_case_workflow_check check(true));
create table tw_identity.data_case_events(submission_id uuid,revision int,actor_id uuid,state text,reason text,created_at timestamptz default now());
create table tw_identity.approval_output_rule_versions(org_id uuid,group_id uuid,rule_version int,policy text);
create table tw_identity.approval_output_releases(submission_id uuid);
create table tw_identity.output_receipts(submission_id uuid, release_id uuid,document_count int,acknowledged_at timestamptz);
create table tw_identity.audit(actor_id uuid,org_id uuid,event text,target_id uuid);
create table tw_identity.data_submissions(id uuid primary key default gen_random_uuid(),org_id uuid,group_id uuid,applicant_id uuid,rule_version int,status text default 'draft',
revision int default 1,metadata_values jsonb default '{}',updated_at timestamptz,created_at timestamptz,creation_key uuid,receipt_id uuid,submitted_at timestamptz);
create function tw_identity.actor() returns uuid language sql as $$select current_setting('test.actor')::uuid$$;
create function tw_identity.require_data_intake() returns void language sql as $$select$$;
create function tw_identity.require_data_processing() returns void language sql as $$select$$;
create function tw_identity.require_file_lifecycle() returns void language sql as $$select$$;
create function tw_identity.configured_destination_accepts_new_files(uuid) returns boolean language sql as $$select true$$;
create function tw_identity.member_of(uuid,uuid) returns boolean language sql as $$select exists(select 1 from tw_identity.group_grants where org_id=$1 and principal_id=$2)$$;
create function tw_identity.intake_allows_v1(uuid,uuid) returns boolean language sql as $$select true$$;
create function tw_identity.native_applicant_eligible(uuid,uuid) returns boolean language sql as $$select status='active' from tw_identity.groups where org_id=$1 and id=$2$$;
create function tw_billing_private.annual_term_v1(uuid) returns int language sql as $$select 1$$;

create function tw_identity.group_directory_lock(uuid,uuid) returns void language sql as $$select$$;
create function tw_identity.data_staff_role(uuid,uuid,uuid) returns text language sql as $$
 select preset from tw_identity.group_grants where org_id=$1 and group_id=$2 and principal_id=$3
$$;
create function tw_identity.data_staff_detail(o uuid,g uuid,sid uuid) returns jsonb language plpgsql as $$
declare r tw_identity.data_submissions%rowtype; a uuid:=tw_identity.actor(); allowed text[]; st text;
begin
 select * into strict r from tw_identity.data_submissions where id=sid and org_id=o and group_id=g;
 select state into st from tw_identity.data_case_workflow where submission_id=sid;
 allowed:=case when st is null then array['start_review'] when st='in_review' then array['approve','reject']
  when st in ('approved','rejected') then array['close'] else '{}'::text[] end;
 return jsonb_build_object('submission',r.id,'allowedCommands',allowed,'workflow',jsonb_build_object('state',st));
end $$;
create function tw_identity.data_staff_command(o uuid,g uuid,sid uuid,rev int,cmd text,reason text) returns jsonb language plpgsql as $$
declare st text; d text;
begin
 if not (tw_identity.data_staff_detail(o,g,sid)->'allowedCommands' ? cmd) then raise exception 'Denied';end if;
 st:=case cmd when 'start_review' then 'in_review' when 'approve' then 'approved' when 'reject' then 'rejected' else 'closed' end;
 select decision into d from tw_identity.data_case_workflow where submission_id=sid;
 insert into tw_identity.data_case_workflow(submission_id,state,decision,closed_at)
 values(sid,st,case when st in ('approved','rejected') then st else d end,case when st='closed' then now() end)
 on conflict(submission_id) do update set state=excluded.state,decision=excluded.decision,closed_at=excluded.closed_at;
 update tw_identity.data_submissions set revision=rev+1 where id=sid and revision=rev;
 if not found then raise exception 'Stale';end if;
 insert into tw_identity.data_case_events values(sid,rev+1,tw_identity.actor(),st,reason);
 return tw_identity.data_staff_detail(o,g,sid);
end $$;
create function tw_identity.data_create_draft(o uuid,g uuid,v int,k uuid) returns jsonb language sql as $$
 insert into tw_identity.data_submissions(org_id,group_id,applicant_id,rule_version,creation_key)
 values(o,g,tw_identity.actor(),v,k) returning jsonb_build_object('submissionId',id)
$$;
create function tw_identity.data_repeat_check(uuid,uuid,uuid,text) returns void language sql as $$select$$;
