-- Apply atomically after group-dashboard and intake availability.
-- No application data or permissions are rewritten. Abort on unexpected predecessors.
create function pg_temp.tw_revision_patch(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Review predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;

-- Live publishing holds the organization and group locks. Mark the next version
-- before updating its plan. Rollback removes both the marker and the plan change.
select pg_temp.tw_revision_patch('publish_live_v1',$old$
 compatible:=coalesce(plan.slots,'[]')=next_slots and same_access and same_policy and live.repeat_policy=b->>'repeat';
 if not compatible and tw_identity.unfinished_group_v1(o,g) then
  raise exception 'Finish open applications before changing documents, repeat rules or access' using errcode='40001';
 end if;$old$,'');
select pg_temp.tw_revision_patch('publish_live_v1',$old$
 insert into tw_identity.live_revisions_v1 values(o,g,live.version+1,
   case when compatible then coalesce(previous_first,live.version) else live.version+1 end);$old$,'');
select pg_temp.tw_revision_patch('publish_live_v1',$old$if next_slots<>coalesce(plan.slots,'[]') then$old$,
$new$insert into tw_identity.live_revisions_v1 values(o,g,live.version+1,coalesce(previous_first,live.version));
 if next_slots<>coalesce(plan.slots,'[]') then$new$);

select pg_temp.tw_revision_patch('publish_live_v1','next_slots jsonb; compatible boolean;', 'next_slots jsonb;');

-- Only the owner publication transaction can stage a future version. Keep
-- out-of-band plan changes and changes of storage destination protected.
select pg_temp.tw_revision_patch('protect_group_v1',$old$if tg_table_name='group_attachment_plans' then$old$,
$new$if tg_table_name='group_attachment_plans' then
  if new.mode='talaworks_managed' and new.mode=old.mode and new.destination_id=old.destination_id
   and new.org_id=old.org_id and new.group_id=old.group_id and exists(
    select 1 from tw_identity.live_revisions_v1 x
     where x.org_id=new.org_id and x.group_id=new.group_id
       and x.version=(select max(version)+1 from tw_identity.intake_rule_versions
                       where org_id=new.org_id and group_id=new.group_id)
   ) then return new; end if;$new$);

-- The intake limit is counted per published version. Keep the existing group
-- access, schedule, full/paused checks and follow-up exemption in place.
select pg_temp.tw_revision_patch('intake_admit_v1',$old$if new.status='submitted' and policy.maximum is not null and not exists$old$,
$new$if new.status='submitted' and policy.maximum is not null
  and new.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=new.org_id and group_id=new.group_id)
  and not exists$new$);

-- For existing flows the immutable per-version slots are authoritative. Retain
-- exact mode/destination matches, and insist the current plan is published.
-- New starts always require the exact current slot list as before.
do $edit$
declare
 n text;
 predicate text:=$match$(p.slots=v.slots or (
  tw_identity.live_version_v1(v.org_id,v.group_id,v.rule_version) and exists(
   select 1 from tw_identity.attachment_rule_versions latest
    where latest.org_id=v.org_id and latest.group_id=v.group_id
      and latest.rule_version>v.rule_version and latest.mode=p.mode
      and latest.destination_id=p.destination_id and latest.slots=p.slots
      and latest.rule_version=(select max(version) from tw_identity.intake_rule_versions
                               where org_id=v.org_id and group_id=v.group_id)
  )))$match$;
begin
 foreach n in array array['my_attachment_readiness','my_attachment_status','reserve_attachment',
                           'attachment_transfer_context','require_committed_file_slots'] loop
  perform pg_temp.tw_revision_patch(n,'p.slots=v.slots',predicate);
 end loop;
 perform pg_temp.tw_revision_patch('case_activity_v1','gp.slots=ar.slots',
  replace(replace(predicate,'p.','gp.'),'v.','ar.'));
end $edit$;
drop function pg_temp.tw_revision_patch(text,text,text);
