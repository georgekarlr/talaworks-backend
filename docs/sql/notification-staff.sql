-- After receipt-authors.sql and the appointment, workspace and mail migrations.
-- Keep notification IDs, counters, preferences and email deduplication unchanged.
set local lock_timeout='4s';

-- Match the original event using the same reference as notice_feed_v1.
create function tw_identity.notice_key_v1(sid uuid,k text,ref text)
 returns text language sql immutable strict set search_path='' as $$
 select encode(sha256(convert_to(sid::text||':'||k||':'||ref,'UTF8')),'hex')
$$;

-- Only called for an authorized page or an eligible, claimed email. The
-- scheduler has no user session, so use the verified job viewer in both paths.
create function tw_identity.notice_staff_v1(viewer uuid,sid uuid,k text,notice text,mail boolean)
 returns jsonb language plpgsql stable strict set search_path='' as $$
declare s tw_identity.data_submissions;internal boolean;who uuid;relation text:='from';
 person jsonb;assigned uuid;cover uuid;delegator uuid;seq int;
begin
 select * into s from tw_identity.data_submissions where id=sid and status='submitted';
 if not found then return null;end if;
 internal:=s.applicant_id<>viewer;
 if internal and (tw_identity.member_of(s.org_id,viewer) is not true or coalesce(tw_identity.stage_access_v1(s,viewer),0)<1
  or not exists(select from tw_identity.group_grants g where g.org_id=s.org_id and g.group_id=s.group_id and g.principal_id=viewer))
  then return null;end if;

 if k in ('message','correction') and not internal then
  select m.author_id into who from tw_identity.case_messages_v1 m
   where m.submission_id=sid and m.org_id=s.org_id and m.audience in ('staff','correction')
    and tw_identity.notice_key_v1(sid,k,m.id::text)=notice;
 elsif k in ('in_review','approved','rejected') then
  select e.actor_id into who from tw_identity.data_case_events e
   where e.submission_id=sid and e.state=k and tw_identity.notice_key_v1(sid,k,e.revision::text)=notice;
 elsif k='released' then
  select r.released_by into who from tw_identity.approval_output_releases r
   where r.submission_id=sid and tw_identity.notice_key_v1(sid,k,r.draft_id::text)=notice;
 elsif k='upload' and not internal then
  select x.applicant_id into who from tw_identity.attachment_reservations x
   join tw_identity.committed_attachments t on t.reservation_id=x.id
   where x.submission_id=sid and x.org_id=s.org_id and x.group_id=s.group_id
    and tw_identity.notice_key_v1(sid,k,t.id::text)=notice;
 elsif k='answer' and not internal then
  select (part->>'author')::uuid into who
   from jsonb_array_elements(s.interactive_state->'contributions') with ordinality contributions(part,idx)
   where part ? 'answer' and tw_identity.notice_key_v1(sid,k,idx::text)=notice;
 elsif k in ('appointment_booked','appointment_proposed','appointment_cancelled','appointment_changed','appointment_done') then
  select e.actor_id into who from tw_identity.appointment_events_v1 e
   where e.submission_id=sid and tw_identity.notice_key_v1(sid,k,e.seq::text)=notice;
 elsif k='update' and s.update_requested_version is not null then
  select e.actor_id into who from tw_identity.audit e where e.org_id=s.org_id and e.target_id=sid
   and e.event='updated_form_sent' order by e.created_at desc,e.id desc limit 1;
 end if;

 -- A citizen action or reminder has no staff sender. Distinguish the
 -- current responsible member from an author, including temporary cover.
 if who is null or who=s.applicant_id then
  select j.handler,j.sequence_no,d.backup,d.created_by into assigned,seq,cover,delegator
   from tw_identity.group_assignments_v1 j
   left join tw_identity.data_case_workflow w on w.submission_id=j.submission_id
   left join lateral tw_identity.active_cover_v1(s,j.handler) d on coalesce(w.state,'received') in ('received','in_review')
   where j.submission_id=sid and j.org_id=s.org_id and j.group_id=s.group_id;
  if k='assigned' then
   select h.actor_id into who from tw_identity.task_history_v1 h
    where h.submission_id=sid and h.sequence_no=seq and h.routing is distinct from 'auto'
     and h.actor_id<>assigned;
   relation:='assigned_by';
  elsif k='delegated' then
   who:=delegator;relation:='delegated_by';
  else who:=null;
  end if;
  if who is null then
   who:=coalesce(cover,assigned);
   relation:=case when cover is not null then 'covering' else 'assigned_to' end;
  end if;
 end if;
 if who is null or who=s.applicant_id then return null;end if;
 person:=tw_identity.staff_identity_v1(s.org_id,s.group_id,who,internal);
 if mail then person:=person-'employeeId'-'email';end if;
 return jsonb_strip_nulls(jsonb_build_object('relation',relation,'person',jsonb_build_object(
  'kind','staff','name',person->>'name','mine',case when internal and viewer=who then true end,
  'details',nullif(person-'name','{}'::jsonb))));
end $$;
revoke all on function tw_identity.notice_key_v1(uuid,text,text),
 tw_identity.notice_staff_v1(uuid,uuid,text,text,boolean) from public,anon,authenticated,service_role;

-- Resolve profiles only for the returned page and after claim-time access
-- checks. Never store profile fields in the queue or in read markers.
do $patch$
declare original text; needle text;
begin
 original:=pg_get_functiondef('public.tw_action_center_v1(jsonb)'::regprocedure);
 needle:=$a$'unread',unseen,'expires',deadline$a$;
 if array_length(string_to_array(original,needle),1) is distinct from 2 then raise exception 'Unexpected inbox';end if;
 execute replace(original,needle,needle||$b$,'staff',tw_identity.notice_staff_v1(a,sid,kind,key_id,false)$b$);
 original:=pg_get_functiondef('public.tw_notice_mail_v1(text,text)'::regprocedure);
 needle:=$a$'submissionId',n.sid,'deadline',n.deadline$a$;
 if array_length(string_to_array(original,needle),1) is distinct from 2 then raise exception 'Unexpected mail claim';end if;
 execute replace(original,needle,needle||$b$,'staff',tw_identity.notice_staff_v1(j.viewer,n.sid,n.kind,j.notice_id,true)$b$);
end $patch$;
