-- Existing per-account mutes seed each workspace until its first save.
set local lock_timeout='4s';
alter table tw_identity.notice_settings_v1
 add column workspace_muted jsonb not null default '{}'::jsonb
 check (jsonb_typeof(workspace_muted)='object');

CREATE OR REPLACE FUNCTION public.tw_action_center_v1(p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 a uuid:=tw_identity.actor();cmd text:=p_input->>'action';tab text:=coalesce(p_input->>'filter','all');
 audience_key text:=coalesce(p_input->>'audience','both');pg int:=coalesce((p_input->>'page')::int,0);
 -- Structured audiences identify a workspace. Older clients send role strings.
 workspace boolean:=jsonb_typeof(p_input->'audience')='object';
 org_id uuid; workspace_key text; muted_override jsonb;
 ignored text[];batch text[];result jsonb;signature text;selected text:=p_input->>'id';
begin
 perform tw_identity.require_data_processing();
 if workspace then
  audience_key:=p_input#>>'{audience,role}';
  if audience_key='applicant' and p_input->'audience'='{"role":"applicant"}'::jsonb then
   workspace_key:='applicant';
  elsif audience_key='staff' and (p_input->'audience')-'organizationId'='{"role":"staff"}'::jsonb
    and jsonb_typeof(p_input#>'{audience,organizationId}')='string' then
   org_id:=(p_input#>>'{audience,organizationId}')::uuid;
   if tw_identity.member_of(org_id,a) is not true then
    raise exception 'Organization access required' using errcode='42501';
   end if;
   workspace_key:='staff:'||org_id::text;
  else raise exception 'Invalid workspace' using errcode='22023';end if;
 end if;
 if a is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>1024
  or p_input-array['action','filter','audience','page','id','stamp','muted','email','mailPrefs']<>'{}'::jsonb
  or cmd is null or cmd not in ('list','count','read','read_all','settings')
  or tab not in ('all','unread','action') or audience_key not in ('both','applicant','staff')
  or pg not between 0 and 100000 then raise exception 'Invalid request' using errcode='22023';end if;
 if cmd not in ('list','count') then
  insert into tw_identity.notice_settings_v1(viewer) values(a) on conflict do nothing;
  perform from tw_identity.notice_settings_v1 where viewer=a for update;
 end if;
 if p_input ? 'email' and cmd<>'settings' then raise exception 'Invalid preferences' using errcode='22023';end if;
 if cmd='settings' then
  if p_input ? 'email' then
   if jsonb_typeof(p_input->'email') is distinct from 'array' or jsonb_array_length(p_input->'email')>8 or exists(
     select from jsonb_array_elements_text(p_input->'email') k where k is null or k not in (
      'applicant.applications','applicant.messages','applicant.decisions','applicant.files',
      'staff.applications','staff.messages','staff.files','staff.assignments'))
   then raise exception 'Invalid preferences' using errcode='22023';end if;
   if workspace and exists(select from jsonb_array_elements_text(p_input->'email') k where split_part(k,'.',1)<>audience_key)
    then raise exception 'Invalid email audience' using errcode='22023';end if;
   delete from tw_identity.notice_email_choices_v1 where viewer=a
    and (workspace_key is null or split_part(topic,'.',1)=audience_key) and not ((p_input->'email') ? topic);
   insert into tw_identity.notice_email_choices_v1(viewer,topic)
    select a,k from jsonb_array_elements_text(p_input->'email') k on conflict do nothing;
  end if;
  if jsonb_typeof(p_input->'muted') is distinct from 'array' or jsonb_array_length(p_input->'muted')>5 or exists(
   select from jsonb_array_elements_text(p_input->'muted') k where k is null or k not in ('messages','files','decisions','assignments','applications'))
   then raise exception 'Invalid preferences' using errcode='22023';end if;
  ignored:=array(select distinct jsonb_array_elements_text(p_input->'muted') order by 1);
  if workspace then
   update tw_identity.notice_settings_v1
    set workspace_muted=jsonb_set(workspace_muted,array[workspace_key],to_jsonb(ignored))
    where viewer=a;
  else
   update tw_identity.notice_settings_v1 set muted=ignored where viewer=a;
  end if;
 end if;
 select muted,workspace_muted->workspace_key into ignored,muted_override
  from tw_identity.notice_settings_v1 where viewer=a;
 if muted_override is not null then
  ignored:=array(select jsonb_array_elements_text(muted_override));
 else ignored:=coalesce(ignored,'{}');end if;
 with visible as materialized (
  select f.*,seen.notice_id is null as unseen
  from tw_identity.notice_feed_v1(a) f left join tw_identity.notice_reads_v1 seen on seen.viewer=a and seen.notice_id=f.key_id
  where (workspace_key is null or (f.audience=audience_key and (org_id is null or f.org=org_id)))
   and (f.todo is not null or not (f.category=any(ignored)))
 ), scoped as (
  select * from visible where audience_key='both' or audience=audience_key
 ), filtered as (
  select * from scoped where tab='all' or (tab='action' and todo is not null) or (tab='unread' and unseen)
 ), summary as (
  select count(*) as matches,least(pg,greatest(0,(count(*)-1)/20)) as actual,
    case when cmd<>'count' then coalesce(array_agg(key_id order by key_id) filter(where unseen),'{}') end as keys
  from filtered
 ), items as (
  select * from filtered order by occurred desc,key_id limit case when cmd='count' then 0 else 20 end offset (select actual*20 from summary)
 )
 select jsonb_build_object('unread',(select count(*) from visible where unseen),
   'all',(select count(*) from scoped),'pending',(select count(*) from scoped where todo is not null),
   'newCount',(select count(*) from scoped where unseen),'matched',matches,'matchingUnread',coalesce(cardinality(keys),0),'page',actual,'muted',ignored,
   'items',coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
     'id',key_id,'time',occurred,'audience',audience,'kind',kind,'action',todo,'group',group_name,'stage',stage,'reference',receipt_ref,
     'organizationId',org,'groupId',grp,'submissionId',sid,'unread',unseen,'expires',deadline))
      order by occurred desc,key_id) from items),'[]')),keys
 into result,batch from summary;
 signature:=encode(sha256(convert_to(coalesce(workspace_key||':'||tab||':','')||
  coalesce(array_to_string(batch,','),''),'UTF8')),'hex');
 if cmd='read_all' and (p_input->>'stamp') is distinct from signature then
  raise exception 'Notifications changed' using errcode='40001';end if;
 if cmd in ('read','read_all') then
  if cmd='read' then
   if selected is null or selected !~ '^[0-9a-f]{64}$' then raise exception 'Invalid notification' using errcode='22023';end if;
   if not (selected=any(batch)) and not exists(select from tw_identity.notice_reads_v1 where viewer=a and notice_id=selected)
    then raise exception 'Refresh notifications' using errcode='40001';end if;
   batch:=array[selected];
  end if;
  insert into tw_identity.notice_reads_v1(viewer,notice_id) select a,unnest(batch) on conflict do nothing;
  return public.tw_action_center_v1((p_input-'id'-'stamp')||'{"action":"list"}'::jsonb);
 end if;
 if p_input->'mailPrefs'='true'::jsonb then
  result:=result||jsonb_build_object('mailReady',exists(select from tw_identity.notice_email_start_v1 where verified_at>now()-interval '25 hours'),
    'email',array(select topic from tw_identity.notice_email_choices_v1 where viewer=a
     and (workspace_key is null or split_part(topic,'.',1)=audience_key) order by topic));
 end if;
 return result||jsonb_build_object('stamp',signature);
end $function$;
