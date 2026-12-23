-- Review candidate after D2 output acknowledgment. Run only in an isolated database.
-- Existing versions are never rewritten. Reuse the group lock and revision
-- check in publish_data_rules and the immutable output-rule insert trigger.
begin;
create function tw_identity.approval_rules(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g jsonb; v tw_identity.intake_rule_versions%rowtype;
 r tw_identity.approval_output_rule_versions%rowtype; destinations jsonb;
begin
 perform tw_identity.require_data_processing();
 g:=tw_identity.group_directory_summary(p_org,p_group,a);
 if a is null or coalesce(g->>'myRole','') not in ('Owner','Manager') or g->>'status' is distinct from 'paused' then
  raise exception 'Access denied' using errcode='42501';
 end if;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 select * into r from tw_identity.approval_output_rule_versions where org_id=p_org and group_id=p_group and rule_version=v.version;
 select coalesce(jsonb_agg(jsonb_build_object('destinationId',d.id,'label',d.label)
   order by d.label,d.id),'[]'::jsonb) into destinations
 from tw_identity.attachment_destinations d
 where d.org_id=p_org and d.group_id=p_group and d.enabled and d.verified_at is not null
  and tw_identity.configured_destination_accepts_new_files(d.id) and tw_identity.runtime_destination_registered(d.id);
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,
  'version',v.version,'repeatPolicy',coalesce(v.repeat_policy,'after_closure'),'destinations',destinations,
  'approval',jsonb_build_object('policy',coalesce(r.policy,'status_only'),'destinationId',r.destination_id,
   'slots',coalesce(r.slots,'[]'::jsonb),'requireAcknowledgment',coalesce(r.require_acknowledgment,false)));
end $$;

create function tw_identity.publish_approval_rules(p_org uuid,p_group uuid,p_revision integer,p_repeat text,
 p_policy text,p_destination uuid,p_slots jsonb,p_ack boolean,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); result jsonb;
begin
 perform tw_identity.require_data_processing();
 if a is null or p_confirm is distinct from true or p_ack is null or
    (p_policy='status_only') is distinct from (p_destination is null) or (p_policy='status_only' and p_ack) then
  raise exception 'Invalid approval policy' using errcode='22023';
 end if;
 perform tw_identity.validate_approval_output_slots(p_policy,p_slots);
 result:=tw_identity.publish_data_rules(p_org,p_group,p_revision,p_repeat);
 if coalesce(tw_identity.group_directory_summary(p_org,p_group,a)->>'myRole','') not in ('Owner','Manager') then
  raise exception 'Access denied' using errcode='42501';
 end if;
 if p_policy<>'status_only' then
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and approval_output_enabled and
    attachment_reservations_enabled and attachment_transfers_enabled and approval_output_downloads_enabled and attachment_downloads_enabled) then
   raise exception 'Document service unavailable' using errcode='42501';
  end if;
  perform 1 from tw_identity.attachment_destinations where id=p_destination and org_id=p_org and group_id=p_group
    and enabled and verified_at is not null for update;
  if not found or tw_identity.configured_destination_accepts_new_files(p_destination) is distinct from true
     or tw_identity.runtime_destination_registered(p_destination) is distinct from true then
   raise exception 'Output storage unavailable' using errcode='40001';
  end if;
 end if;
 insert into tw_identity.approval_output_rule_versions(org_id,group_id,rule_version,policy,destination_id,slots,require_acknowledgment)
 values(p_org,p_group,(result->>'version')::integer,p_policy,p_destination,p_slots,p_ack);
 return result||jsonb_build_object('approval',jsonb_build_object('policy',p_policy,'destinationId',p_destination,
   'slots',p_slots,'requireAcknowledgment',p_ack));
end $$;

create function public.tw_d2_approval_rules(p_org uuid,p_group uuid) returns jsonb
language sql security invoker set search_path='' as $$select tw_identity.approval_rules(p_org,p_group)$$;
create function public.tw_d2_publish_approval_rules(p_org uuid,p_group uuid,p_revision integer,p_repeat text,
 p_policy text,p_destination uuid,p_slots jsonb,p_ack boolean,p_confirm boolean) returns jsonb
language sql security invoker set search_path='' as $$
 select tw_identity.publish_approval_rules(p_org,p_group,p_revision,p_repeat,p_policy,p_destination,p_slots,p_ack,p_confirm)
$$;
do $access$
declare fn regprocedure;
begin
 foreach fn in array array[
 'tw_identity.approval_rules(uuid,uuid)'::regprocedure,
 'tw_identity.publish_approval_rules(uuid,uuid,integer,text,text,uuid,jsonb,boolean,boolean)'::regprocedure,
 'public.tw_d2_approval_rules(uuid,uuid)'::regprocedure,
 'public.tw_d2_publish_approval_rules(uuid,uuid,integer,text,text,uuid,jsonb,boolean,boolean)'::regprocedure] loop
  execute format('revoke all on function %s from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup',fn);
  if exists(select 1 from pg_roles where rolname='service_role') then execute format('revoke all on function %s from service_role',fn);end if;
  execute format('grant execute on function %s to authenticated',fn);
 end loop;
end $access$;
commit;
