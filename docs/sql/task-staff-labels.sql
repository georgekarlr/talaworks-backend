-- Apply in one transaction after applicant-identity.sql and organization-staff-profiles.sql.
set local lock_timeout='4s';

-- Reuse the receipt identity policy. Qualify internal names with the same
-- group code used by staff_identity_v1 so namesakes can be distinguished.
-- Only the name leaves this function. Never include contact or employee fields.
create function tw_identity.task_staff_label_v1(o uuid,g uuid,who uuid,internal_view boolean)
 returns text language sql stable strict set search_path='' as $$
 with person as (
  select tw_identity.staff_identity_v1(o,g,who,internal_view)->>'name' as label,
   ' · '||upper(left(md5(g::text||who::text),6)) as suffix
 )
 select case when internal_view and right(label,length(suffix))<>suffix then label||suffix else label end
 from person
$$;
revoke all on function tw_identity.task_staff_label_v1(uuid,uuid,uuid,boolean) from public,anon,authenticated,service_role;

-- Patch only the authorized page, eligible candidates and bounded history.
-- Keep IDs for mutations and reconciliation. An applicant who also works
-- here gets only public staff labels on their own submission.
do $$
declare
 src text:=pg_get_functiondef('tw_identity.queue_page_v1(uuid,uuid,uuid,jsonb,jsonb)'::regprocedure);
 entry record;
begin
 for entry in select * from (values
  ($a$'handler',x.handler,'sequence',x.seq$a$,
   $b$'handler',x.handler,'sequence',x.seq,
    'handlerName',tw_identity.task_staff_label_v1(o,g,x.handler,not x.own),
    'coverName',tw_identity.task_staff_label_v1(o,g,x.backup,not x.own)$b$),
  ($a$case when k.principal_id=a then 'You' when manager then u.email else split_part(u.email,'@',1)||' · '||left(k.principal_id::text,6) end$a$,
   $b$tw_identity.task_staff_label_v1(o,g,k.principal_id,true)$b$),
  ($a$'actor',h.actor_id,'from',h.previous_id,'to',h.handler$a$,
   $b$'actor',h.actor_id,'from',h.previous_id,'to',h.handler,
    'actorName',tw_identity.task_staff_label_v1(o,g,h.actor_id,true),
    'fromName',tw_identity.task_staff_label_v1(o,g,h.previous_id,true),
    'toName',tw_identity.task_staff_label_v1(o,g,h.handler,true)$b$)
 ) as patches(needle,replacement)
 loop
  if cardinality(string_to_array(src,entry.needle)) is distinct from 2 then
   raise exception 'Unexpected task queue dependency: %',entry.needle;
  end if;
  src:=replace(src,entry.needle,entry.replacement);
 end loop;
 execute src;
end $$;
