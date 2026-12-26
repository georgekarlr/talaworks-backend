-- Stage output rules use the existing destination, reservations and verified release path.
create function tw_identity.stage_outputs_v1(s tw_identity.data_submissions) returns setof tw_identity.approval_output_rule_versions
language plpgsql stable security definer set search_path='' as $$
declare v tw_identity.approval_output_rule_versions%rowtype; delivery text;
begin
 select * into v from tw_identity.approval_output_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=s.rule_version;
 if not found then return;end if;
 if exists(select 1 from tw_identity.intake_rule_versions x,lateral jsonb_array_elements(x.interactive_definition->'forms') f
   where x.org_id=s.org_id and x.group_id=s.group_id and x.version=s.rule_version and f->'outcome'->>'delivery' in ('optional_files','required_files')) then
  delivery:=tw_identity.outcome_for_v1(s)->>'delivery';
  if delivery is null or delivery='status_only' then return;end if;
  v.policy:=delivery;
  v.slots:=jsonb_set(v.slots,'{0,minFiles}',case when delivery='required_files' then '1'::jsonb else '0'::jsonb end);
 end if;
 return next v;
end $$;

create function tw_identity.publish_stage_outputs_v1() returns trigger language plpgsql security definer set search_path='' as $$
declare dest uuid;
begin
 if not exists(select 1 from jsonb_array_elements(new.interactive_definition->'forms') f
   where f->'outcome'->>'delivery' in ('optional_files','required_files')) then return new;end if;
 select id into dest from tw_identity.attachment_destinations d
 where d.org_id=new.org_id and d.group_id=new.group_id and d.mode='talaworks_managed'
 and tw_identity.destination_accepts_new_files(d.id) order by d.id limit 1;
 if dest is null or not exists(select 1 from tw_identity.data_intake_gate where singleton and approval_output_enabled
  and staff_output_transfers_enabled and staff_output_pages_enabled and released_output_pages_enabled and approval_output_downloads_enabled)
 then raise exception 'Verified group storage required' using errcode='23514';end if;
 insert into tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,destination_id,policy,slots)
 values(new.org_id,new.group_id,new.version,dest,'optional_files',jsonb_build_array(jsonb_build_object(
  'slotId',gen_random_uuid(),'label','Stage documents','minFiles',0,'maxFiles',5,'maxBytes',10000000,
  'allowedMimeTypes',jsonb_build_array('application/pdf','image/jpeg','image/png'))));
 return new;
end $$;
create trigger stage_outputs_publish after insert on tw_identity.intake_rule_versions
 for each row execute function tw_identity.publish_stage_outputs_v1();
revoke all on function tw_identity.stage_outputs_v1(tw_identity.data_submissions),tw_identity.publish_stage_outputs_v1() from public,anon,authenticated,service_role;

do $files$
declare f regprocedure; n text;
begin
 foreach n in array array['staff_output_readiness','staff_output_page','staff_output_status','approve_and_release_output','guard_output_release_insert',
  'data_staff_detail','guard_approval_output_decision','create_output_draft','reserve_output_attachment','output_case_context',
  'check_information_outputs_v1','finish_information_v1'] loop
  select p.oid::regprocedure into strict f from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace where ns.nspname='tw_identity' and p.proname=n;
  case n
  when 'data_staff_detail' then
   perform pg_temp.tw_edit_stage(f,'from tw_identity.approval_output_rule_versions x','from tw_identity.stage_outputs_v1(r) x');
  when 'guard_approval_output_decision' then
   perform pg_temp.tw_edit_stage(f,'join tw_identity.approval_output_rule_versions v','join lateral tw_identity.stage_outputs_v1(r) v');
  when 'create_output_draft','output_case_context' then
   perform pg_temp.tw_edit_stage(f,'from tw_identity.approval_output_rule_versions where','from tw_identity.stage_outputs_v1(r) where');
  when 'reserve_output_attachment' then
   perform pg_temp.tw_edit_stage(f,'from tw_identity.approval_output_rule_versions v0 join tw_identity.data_submissions s on',
    'from tw_identity.data_submissions s join lateral tw_identity.stage_outputs_v1(s) v0 on');
  when 'finish_information_v1' then
   perform pg_temp.tw_edit_stage(f,'from tw_identity.approval_output_rule_versions x','from tw_identity.stage_outputs_v1(new) x');
  when 'check_information_outputs_v1' then
   perform pg_temp.tw_edit_stage(f,$a$and f->'outcome'->>'role'='information'$a$,
    $a$and f->'outcome'->>'role'='information' and (coalesce(f->'outcome'->>'delivery','status_only')<>'status_only' or
     not exists(select 1 from jsonb_array_elements(v.interactive_definition->'forms') h where h->'outcome'->>'delivery' in ('optional_files','required_files')))$a$);
  else
   perform pg_temp.tw_edit_stage(f,'from tw_identity.approval_output_rule_versions where','from tw_identity.stage_outputs_v1(s) where');
  end case;
  if n='staff_output_readiness' then
   perform pg_temp.tw_edit_stage(f,$a$'canReviewRelease',allowed,$a$,$a$'canReviewRelease',allowed and tw_identity.decision_permitted_v1(s,a,'approve'),$a$);
  end if;
 end loop;
end $files$;
-- No legacy release rules are activated as a side effect.
do $gate$
begin
 if exists(select 1 from tw_identity.approval_output_rule_versions) or not tw_identity.storage_retained_capacity_ready_v2(null) then
  raise exception 'Review existing output rules and capacity first';end if;
 update tw_identity.data_intake_gate set approval_output_enabled=true,staff_output_pages_enabled=true,
  staff_output_transfers_enabled=true,released_output_pages_enabled=true,approval_output_downloads_enabled=true
  where singleton and enabled and processing_enabled and file_lifecycle_enabled and not approval_output_enabled;
 if not found then raise exception 'Unexpected gate';end if;
end $gate$;
