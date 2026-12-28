-- After organization-staff-profiles.sql. Resolve the actor recorded at the time
-- of each action, using that receipt's current group and visibility settings.
set local lock_timeout='4s';
create function tw_identity.receipt_author_v1(s tw_identity.data_submissions,who uuid,kind text,reason text default null)
 returns jsonb language plpgsql stable set search_path='' as $$
declare viewer uuid:=tw_identity.actor();internal boolean;person jsonb;
begin
 if viewer is null or s.status is distinct from 'submitted' or kind not in ('staff','correction','in_review','approved','rejected','closed')
  then return null;end if;
 internal:=viewer<>s.applicant_id;
 if internal and (tw_identity.member_of(s.org_id,viewer) is not true or coalesce(tw_identity.stage_access_v1(s,viewer),0)<1)
  then return null;end if;
 if kind='closed' and (who=s.applicant_id or (reason='Closed automatically after rejection.' and
  exists(select from tw_identity.data_case_events d where d.submission_id=s.id and d.state='rejected' and d.actor_id=who)))
  then return jsonb_build_object('kind','system');end if;
 if who is null or who=s.applicant_id then return null;end if;
 person:=tw_identity.staff_identity_v1(s.org_id,s.group_id,who,internal);
 return jsonb_strip_nulls(jsonb_build_object('kind','staff','name',person->>'name',
  'mine',case when internal and who=viewer then true end,'details',nullif(person-'name','{}'::jsonb)));
end $$;

-- Preserve the authorized history and order verbatim. An unmatched entry
-- stays unattributed rather than borrowing a name from the current handler.
create function tw_identity.authored_workflow_v1(sid uuid,w jsonb)
 returns jsonb language sql stable set search_path='' as $$
 select case when jsonb_typeof(w->'history')='array' then jsonb_set(w,'{history}',coalesce((
  select jsonb_agg(x.entry || jsonb_strip_nulls(jsonb_build_object('author',(
   select tw_identity.receipt_author_v1(s,e.actor_id,e.state,e.reason)
   from tw_identity.data_case_events e join tw_identity.data_submissions s on s.id=e.submission_id
   where e.submission_id=sid and e.state=x.entry->>'state' and e.created_at=(x.entry->>'createdAt')::timestamptz
    and e.reason is not distinct from (x.entry->>'reason')
   ))) order by x.pos)
  from jsonb_array_elements(w->'history') with ordinality x(entry,pos)
 ),'[]'::jsonb)) else w end
$$;
revoke all on function tw_identity.receipt_author_v1(tw_identity.data_submissions,uuid,text,text),
 tw_identity.authored_workflow_v1(uuid,jsonb) from public,anon,authenticated,service_role;

-- Document acknowledgement has its own strict contract. Only enrich the history read.
create function tw_identity.my_authored_history_v1(p_id uuid)
 returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb:=tw_identity.data_my_history(p_id);
begin
 return jsonb_set(result,'{workflow}',tw_identity.authored_workflow_v1(p_id,result->'workflow'));
end $$;
revoke all on function tw_identity.my_authored_history_v1(uuid) from public,anon,authenticated,service_role;
grant execute on function tw_identity.my_authored_history_v1(uuid) to authenticated;

create function pg_temp.author_patch(n text,needle text,replacement text) returns void language plpgsql as $$
declare original text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc
  where pronamespace=case when n='tw_d1_my_history' then 'public'::regnamespace else 'tw_identity'::regnamespace end and proname=n;
 if array_length(string_to_array(original,needle),1) is distinct from 2 then raise exception 'Unexpected receipt author dependency %',n;end if;
 execute replace(original,needle,replacement);
end $$;
select pg_temp.author_patch('tw_d1_my_history',
 $a$select tw_identity.data_my_history(p_id)$a$,$b$select tw_identity.my_authored_history_v1(p_id)$b$);
select pg_temp.author_patch('data_staff_detail',
 $a$'workflow',st,'allowedCommands'$a$,$b$'workflow',tw_identity.authored_workflow_v1(r.id,st),'allowedCommands'$b$);
select pg_temp.author_patch('case_activity_v1',
 $a$'kind',m.audience,'own',m.author_id=a$a$,
 $b$'kind',m.audience,'author',case when m.audience in ('staff','correction') then
   (select tw_identity.receipt_author_v1(source,m.author_id,m.audience)
    from tw_identity.data_submissions source where source.id=m.submission_id and source.org_id=m.org_id) end,
  'own',m.author_id=a$b$);

-- Only the already-authorized branch of the timeline builds these events.
do $patch$
declare original text;updated text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc where pronamespace='tw_identity'::regnamespace and proname='application_timeline_v1';
 updated:=original;
 updated:=replace(updated,$a$'state',e.kind,'time',e.at_time$a$,
  $b$'state',e.kind,'time',e.at_time,'author',tw_identity.receipt_author_v1(s,e.who,e.kind,e.note)$b$);
 updated:=replace(updated,$a$c.revision::bigint seq from tw_identity.data_case_events c$a$,
  $b$c.revision::bigint seq,c.actor_id who,c.reason note from tw_identity.data_case_events c$b$);
 updated:=replace(updated,$a$select m.audience,m.sent_at,m.id from tw_identity.case_messages_v1 m$a$,
  $b$select m.audience,m.sent_at,m.id,m.author_id,null::text from tw_identity.case_messages_v1 m$b$);
 if updated=original or position('receipt_author_v1(s,e.who' in updated)=0 then raise exception 'Unexpected timeline';end if;
 execute updated;
end $patch$;
