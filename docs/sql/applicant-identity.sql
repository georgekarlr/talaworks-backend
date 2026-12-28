-- After notification-staff.sql, citizen profiles, workspace and receipt authors.
set local lock_timeout='4s';
alter table tw_identity.citizen_profiles_v1 add column share_name boolean not null default false;

-- A sharing change participates in the same revision check as a profile edit.
-- Older clients cannot enable sharing and clearing the name always resets it.
CREATE OR REPLACE FUNCTION public.tw_citizen_profile_v1(p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 a uuid:=tw_identity.actor();cmd text:=p_input->>'action';
 row_data tw_identity.citizen_profiles_v1%rowtype;
 personal_data jsonb:=p_input->'personal';business_data jsonb:=p_input->'businesses';
begin
 if a is null or not exists(select from tw_identity.principals where id=a and state='active') then
  raise exception 'Sign in required' using errcode='42501';end if;
 if p_input in ('{"action":"read"}'::jsonb,'{"action":"read","includeSharing":true}'::jsonb) then
  select * into row_data from tw_identity.citizen_profiles_v1 where principal_id=a;
  if not found then return jsonb_build_object('owner',a,'revision',0,'personal',null,'businesses','[]'::jsonb);end if;
 elsif cmd='save' and jsonb_typeof(p_input)='object' and octet_length(p_input::text)<=49152
  and p_input-array['action','revision','personal','businesses','shareName']='{}'::jsonb
  and (not p_input ? 'shareName' or jsonb_typeof(p_input->'shareName')='boolean')
  and jsonb_typeof(p_input->'revision')='number' and p_input->>'revision' ~ '^[0-9]{1,10}$'
  and jsonb_typeof(business_data)='array' and jsonb_array_length(business_data)<=10 then
  if not tw_identity.valid_profile_v1(personal_data,false) or exists(
    select from jsonb_array_elements(business_data) b where not tw_identity.valid_profile_v1(b,true)
  ) then raise exception 'Invalid profile' using errcode='22023';end if;
  insert into tw_identity.citizen_profiles_v1(principal_id) values(a) on conflict do nothing;
  update tw_identity.citizen_profiles_v1 set personal=personal_data,businesses=business_data,
    share_name=case when nullif(btrim(personal_data->>'fullName'),'') is null then false
     when p_input ? 'shareName' then (p_input->>'shareName')::boolean
     else share_name and personal->>'fullName'=personal_data->>'fullName' end,
    revision=revision+1,updated_at=now() where principal_id=a and revision=(p_input->>'revision')::int
   returning * into row_data;
  if not found then raise exception 'Refresh profile' using errcode='40001';end if;
 else raise exception 'Invalid profile command' using errcode='22023';end if;
 return jsonb_build_object('owner',a,'revision',row_data.revision,'personal',row_data.personal,'businesses',row_data.businesses)
  ||case when p_input ? 'includeSharing' or p_input ? 'shareName'
     then jsonb_build_object('shareName',row_data.share_name) else '{}'::jsonb end;
end
$function$;

-- Only use the submitted account, never an answer, business or login email.
-- Callers have already selected the permitted receipt. No external lookup by ID.
create function tw_identity.applicant_label_v1(sid uuid) returns text
 language sql stable strict set search_path='' as $$
 select concat_ws(' · ',
  case when p.share_name and u.state='active' then
   nullif(btrim(regexp_replace(p.personal->>'fullName','[[:cntrl:]]',' ','g')),'') end,
  upper(left(encode(sha256(convert_to('applicant:'||s.org_id::text||':'||s.applicant_id::text,'UTF8')),'hex'),10)))
 from tw_identity.data_submissions s
 left join tw_identity.citizen_profiles_v1 p on p.principal_id=s.applicant_id
 left join tw_identity.principals u on u.id=s.applicant_id
 where s.id=sid and s.status='submitted'
$$;
revoke all on function tw_identity.applicant_label_v1(uuid) from public,anon,authenticated,service_role;

create function pg_temp.applicant_change(n text,needle text,replacement text) returns void language plpgsql as $$
declare original text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc
  where pronamespace=case when left(n,3)='tw_' then 'public'::regnamespace else 'tw_identity'::regnamespace end and proname=n;
 if array_length(string_to_array(original,needle),1) is distinct from 2 then raise exception 'Unexpected applicant dependency %',n;end if;
 execute replace(original,needle,replacement);
end $$;

select pg_temp.applicant_change('data_staff_list',
 $a$'groupName',q.name,'receiptId'$a$,$b$'groupName',q.name,'applicant',tw_identity.applicant_label_v1(q.id),'receiptId'$b$);
select pg_temp.applicant_change('data_staff_detail',
 $a$'workflow',tw_identity.authored_workflow_v1(r.id,st)$a$,$b$'applicant',tw_identity.applicant_label_v1(r.id),'workflow',tw_identity.authored_workflow_v1(r.id,st)$b$);
select pg_temp.applicant_change('queue_page_v1',
 $a$'id',x.id,'receipt',x.receipt_id$a$,$b$'id',x.id,'receipt',x.receipt_id,'applicant',tw_identity.applicant_label_v1(x.id)$b$);
select pg_temp.applicant_change('queue_page_v1',
 $a$caption,route,receipt_id::text$a$,$b$caption,route,receipt_id::text,tw_identity.applicant_label_v1(x.id)$b$);
select pg_temp.applicant_change('tw_action_center_v1',
 $a$'staff',tw_identity.notice_staff_v1(a,sid,kind,key_id,false)$a$,
 $b$'staff',tw_identity.notice_staff_v1(a,sid,kind,key_id,false),
    'applicant',case when audience='staff' then tw_identity.applicant_label_v1(sid) end$b$);
select pg_temp.applicant_change('tw_notice_mail_v1',
 $a$'staff',tw_identity.notice_staff_v1(j.viewer,n.sid,n.kind,j.notice_id,true)$a$,
 $b$'staff',tw_identity.notice_staff_v1(j.viewer,n.sid,n.kind,j.notice_id,true),
    'applicant',case when n.audience='staff' then tw_identity.applicant_label_v1(n.sid) end$b$);
