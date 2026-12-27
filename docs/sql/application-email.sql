-- Apply after action-center.sql. Keep consent and delivery metadata private.
set local lock_timeout='4s';
alter table tw_identity.notice_settings_v1 add column mail_checked_at timestamptz;
create table tw_identity.notice_email_choices_v1(
 viewer uuid references tw_identity.notice_settings_v1 on delete cascade,
 topic text not null, since timestamptz not null default clock_timestamp(), primary key(viewer,topic)
);
create table tw_identity.notice_email_jobs_v1(
 id uuid primary key default gen_random_uuid(), viewer uuid not null, notice_id text not null,
 state text not null default 'pending' check(state in ('pending','sending','accepted','failed','uncertain','skipped')),
 attempts int not null default 0, token uuid, created_at timestamptz not null default now(),
 next_at timestamptz not null default now(),unique(viewer,notice_id)
);
create index notice_email_pending on tw_identity.notice_email_jobs_v1(next_at,id) where state='pending';
create table tw_identity.notice_email_start_v1(singleton boolean primary key check(singleton),since timestamptz,verified_at timestamptz,check_after timestamptz not null default now());
alter table tw_identity.notice_email_choices_v1 enable row level security;
alter table tw_identity.notice_email_jobs_v1 enable row level security;
alter table tw_identity.notice_email_start_v1 enable row level security;
revoke all on tw_identity.notice_email_choices_v1,tw_identity.notice_email_jobs_v1,tw_identity.notice_email_start_v1
 from public,anon,authenticated,service_role;

-- A scheduled scan has no interactive actor. Resolve continuation eligibility
-- against the applicant on the submission, the same identity as in the inbox.
CREATE OR REPLACE FUNCTION tw_identity.notice_eligible_v1(p_org uuid, p_group uuid, a uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
 return exists(select 1 from tw_identity.groups g join tw_identity.organizations o on o.id=g.org_id
 join tw_identity.group_intake_settings s on s.org_id=g.org_id and s.group_id=g.id
 join tw_identity.principals p on p.id=a
 join tw_identity.identities i on i.principal_id=a
 where exists(select 1 from tw_billing_private.annual_term_v1(p_org)) and g.org_id=p_org and g.id=p_group and g.status='active' and tw_identity.intake_allows_v1(p_org,p_group) and o.status='active' and p.state='active'
 and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=a::text and i.status='active'
 and (s.eligibility_mode='open_authenticated' or exists(select 1 from tw_identity.group_applicants x where x.org_id=p_org and x.group_id=p_group and x.principal_id=a)));
end $function$
;
revoke all on function tw_identity.notice_eligible_v1(uuid,uuid,uuid) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION tw_identity.notice_next_v1(s tw_identity.data_submissions)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare policy jsonb;dest tw_identity.group_connections_v1%rowtype;
begin
 if s.interactive_state->>'nextForm' is not null then
  return not exists(select from tw_identity.stage_visits_v1 v join tw_identity.data_submissions c on c.id=v.child_id
   where v.source_id=s.id and c.status='submitted') and tw_identity.live_version_v1(s.org_id,s.group_id,s.rule_version)
   and tw_identity.notice_eligible_v1(s.org_id,s.group_id,s.applicant_id);
 end if;
 policy:=tw_identity.outcome_for_v1(s);
 if coalesce(policy->>'next','') not in ('optional','required')
  or exists(select from tw_identity.connected_visits_v1 v left join tw_identity.data_submissions c on c.id=v.child_id
     where v.child_id=s.id or (v.source_id=s.id and (v.child_id is null or c.status='submitted'))) then return false;end if;
 select * into dest from tw_identity.group_connections_v1 where org_id=s.org_id and source_id=s.group_id and id=(policy->>'connection')::uuid;
 return found and tw_identity.connection_valid_v1(dest) and tw_identity.notice_eligible_v1(s.org_id,dest.target_id,s.applicant_id);
end $function$
;

CREATE OR REPLACE FUNCTION public.tw_action_center_v1(p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 a uuid:=tw_identity.actor();cmd text:=p_input->>'action';tab text:=coalesce(p_input->>'filter','all');
 audience_key text:=coalesce(p_input->>'audience','both');pg int:=coalesce((p_input->>'page')::int,0);
 ignored text[];batch text[];result jsonb;signature text;selected text:=p_input->>'id';
begin
 perform tw_identity.require_data_processing();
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
   delete from tw_identity.notice_email_choices_v1 where viewer=a and not ((p_input->'email') ? topic);
   insert into tw_identity.notice_email_choices_v1(viewer,topic)
    select a,k from jsonb_array_elements_text(p_input->'email') k on conflict do nothing;
  end if;
  if jsonb_typeof(p_input->'muted') is distinct from 'array' or jsonb_array_length(p_input->'muted')>5 or exists(
   select from jsonb_array_elements_text(p_input->'muted') k where k is null or k not in ('messages','files','decisions','assignments','applications'))
   then raise exception 'Invalid preferences' using errcode='22023';end if;
  update tw_identity.notice_settings_v1 set muted=array(select distinct jsonb_array_elements_text(p_input->'muted') order by 1)
   where viewer=a;
 end if;
 select muted into ignored from tw_identity.notice_settings_v1 where viewer=a;
 ignored:=coalesce(ignored,'{}');
 with visible as materialized (
  select f.*,seen.notice_id is null as unseen
  from tw_identity.notice_feed_v1(a) f left join tw_identity.notice_reads_v1 seen on seen.viewer=a and seen.notice_id=f.key_id
  where f.todo is not null or not (f.category=any(ignored))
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
 signature:=encode(sha256(convert_to(coalesce(array_to_string(batch,','),''),'UTF8')),'hex');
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
    'email',array(select topic from tw_identity.notice_email_choices_v1 where viewer=a order by topic));
 end if;
 return result||jsonb_build_object('stamp',signature);
end $function$
;

-- Only the signed scheduler can request a job. Never accept caller-supplied
-- addresses, URLs, content or viewer IDs. Recheck live access on every claim.
create function tw_identity.notice_emailable_v1(a uuid)
 returns table(notice_id text,kind text,audience text,org uuid,grp uuid,sid uuid,deadline timestamptz,recipient text)
 language sql stable set search_path='' as $$
 select f.key_id,f.kind,f.audience,f.org,f.grp,f.sid,f.deadline,u.email::text
 from tw_identity.notice_feed_v1(a) f
 join tw_identity.notice_email_choices_v1 c on c.viewer=a and c.topic=f.audience||'.'||f.category
 join tw_identity.principals p on p.id=a and p.state='active'
 join auth.users u on u.id=a
 cross join tw_identity.notice_email_start_v1 enabled
 where enabled.since is not null and enabled.verified_at>now()-interval '25 hours'
  and u.email_confirmed_at is not null and u.email is not null and u.deleted_at is null
  and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())
  and f.occurred>=greatest(c.since,enabled.since,u.email_confirmed_at,now()-interval '24 hours')
  and f.occurred<=now() and (f.deadline is null or f.deadline>now())
  and (f.kind<>'correction' or f.todo='correct')
$$;
revoke all on function tw_identity.notice_emailable_v1(uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.tw_notice_mail_v1(p_body text, p_mac text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 req jsonb; cmd text; j tw_identity.notice_email_jobs_v1%rowtype; n record; who uuid;
 ts bigint:=floor(extract(epoch from clock_timestamp())); k bytea; mac bytea; supplied bytea; diff integer:=0;
 disposition text;
begin
 if p_body is null or octet_length(p_body)>4096 or p_mac is null or p_mac!~'^[0-9a-f]{64}$'
 then raise exception 'Access denied' using errcode='42501';end if;
 select material into strict k from tw_attachment_http_private.owner_file_key_v1 where singleton;
 mac:=extensions.hmac(convert_to('talaworks-mail-v1'||chr(10)||p_body,'UTF8'),k,'sha256');
 supplied:=decode(p_mac,'hex');
 for i in 0..31 loop diff:=diff | (get_byte(mac,i) # get_byte(supplied,i));end loop;
 if diff<>0 then raise exception 'Access denied' using errcode='42501';end if;
 req:=p_body::jsonb; cmd:=req->>'action';
 if cmd is null or cmd not in ('scan','verified','claim','finish') or (req->>'expires')::bigint is null
 or (req->>'expires')::bigint not between ts and ts+60
 then raise exception 'Access denied' using errcode='42501';end if;
 delete from tw_attachment_http_private.owner_file_nonce_v1 where expires<ts;
 insert into tw_attachment_http_private.owner_file_nonce_v1 values ((req->>'nonce')::uuid,(req->>'expires')::bigint);

 if cmd='verified' then
  update tw_identity.notice_email_start_v1 set since=coalesce(since,now()),verified_at=now(),check_after=now()+interval '24 hours';
  return jsonb_build_object('status','ready');
 end if;
 if cmd='scan' then
  insert into tw_identity.notice_email_start_v1(singleton) values(true) on conflict do nothing;
  update tw_identity.notice_email_start_v1 set check_after=now()+interval '5 minutes' where check_after<=now();
  if found then return jsonb_build_object('status','verify');end if;
  if not exists(select from tw_identity.notice_email_start_v1 where verified_at>now()-interval '25 hours')
   then return jsonb_build_object('status','paused');end if;
  delete from tw_identity.notice_email_jobs_v1 where created_at<now()-interval '30 days';
  update tw_identity.notice_email_jobs_v1 set state='uncertain',token=null
   where state='sending' and next_at<now()-interval '10 minutes';
  for who in select s.viewer from tw_identity.notice_settings_v1 s
   where exists(select from tw_identity.notice_email_choices_v1 c where c.viewer=s.viewer)
   order by s.mail_checked_at nulls first,s.viewer limit 25 for update of s skip locked
  loop
   insert into tw_identity.notice_email_jobs_v1(viewer,notice_id)
    select who,f.notice_id from tw_identity.notice_emailable_v1(who) f
    on conflict do nothing;
   update tw_identity.notice_settings_v1 set mail_checked_at=clock_timestamp() where viewer=who;
  end loop;
  return jsonb_build_object('status','scanned');
 elsif cmd='claim' then
  for j in select * from tw_identity.notice_email_jobs_v1 where state='pending' and next_at<=now()
   order by next_at,id limit 20 for update skip locked
  loop
   select * into n from tw_identity.notice_emailable_v1(j.viewer) f where f.notice_id=j.notice_id;
   if not found then
    update tw_identity.notice_email_jobs_v1 set state='skipped' where id=j.id;
    continue;
   end if;
   update tw_identity.notice_email_jobs_v1 set state='sending',token=gen_random_uuid(),next_at=now(),attempts=attempts+1
    where id=j.id returning * into j;
   return jsonb_build_object('status','sending','job',j.id,'token',j.token,'to',n.recipient,
    'kind',n.kind,'audience',n.audience,'organizationId',n.org,'groupId',n.grp,'submissionId',n.sid,'deadline',n.deadline);
  end loop;
  return jsonb_build_object('status','idle');
 end if;
 disposition:=req->>'result';
 if disposition is null or disposition not in ('accepted','retry','failed','uncertain') then
  raise exception 'Invalid result' using errcode='22023';end if;
 update tw_identity.notice_email_jobs_v1 set token=null,
  state=case when disposition<>'retry' then disposition when attempts>=5 then 'failed' else 'pending' end,
  next_at=now()+interval '2 minutes'*power(3,attempts-1)
 where id=(req->>'job')::uuid and state='sending' and token=(req->>'token')::uuid;
 if not found then raise exception 'Invalid claim' using errcode='42501';end if;
 return jsonb_build_object('status','recorded');
end $function$;
revoke all on function public.tw_notice_mail_v1(text,text) from public,authenticated,service_role;
grant execute on function public.tw_notice_mail_v1(text,text) to anon;
notify pgrst,'reload schema';
