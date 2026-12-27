-- All recipient authority and deduplication stay in this application.
create table tw_terms_v2.notice_consent(
 id uuid primary key default gen_random_uuid(), subject uuid not null, actor uuid not null,
 channel text not null check(channel in ('email','push')), destination text not null,
 since timestamptz not null default clock_timestamp(), stopped timestamptz,
 check(length(destination) between 6 and 2048)
);
create unique index notice_active on tw_terms_v2.notice_consent(subject,actor,channel,destination) where stopped is null;
create index notice_destination on tw_terms_v2.notice_consent(destination) where stopped is null and channel='push';
create table tw_terms_v2.notice_attempts(
 id uuid primary key default gen_random_uuid(), subject uuid not null, actor uuid not null, channel text not null,
 consent uuid references tw_terms_v2.notice_consent, reminder bigint references tw_terms_v2.reminders,
 state text not null check(state in ('sending','accepted','retry','uncertain','failed','gone','cancelled')),
 attempts int not null default 1, started timestamptz not null default clock_timestamp(), next_at timestamptz,
 lease uuid not null default gen_random_uuid(), unique(consent,reminder)
);
create index notice_history on tw_terms_v2.notice_attempts(subject,actor,started desc);
create index notice_pending on tw_terms_v2.notice_attempts(state,next_at);
alter table tw_terms_v2.notice_consent enable row level security;
alter table tw_terms_v2.notice_attempts enable row level security;
revoke all on tw_terms_v2.notice_consent,tw_terms_v2.notice_attempts from public,anon,authenticated,service_role;

create function tw_terms_v2.address(s uuid,a uuid) returns text language sql stable set search_path='' as $$
 select tw_team.email_for(a) from tw_identity.organizations o
 join tw_identity.memberships m on m.org_id=o.id and m.principal_id=o.owner_id and m.status='active'
 where o.id=s and o.status='active' and (o.owner_id=a or exists(
  select from tw_team.contacts t where t.org=s and t.member=a and t.owner_id=o.owner_id and 'alerts'=any(t.rights) and tw_team.eligible(t)))
$$;
revoke all on function tw_terms_v2.address from public,anon,authenticated,service_role;

create function tw_terms_v2.current_notice(n tw_terms_v2.reminders,ls tw_terms_v2.lifecycle_state,policy jsonb) returns boolean
 language sql stable set search_path='' set timezone='Asia/Manila' as $$
 select ls.checked>now()-interval '5 minutes' and n.recorded>=now()-interval '24 hours' and
 case n.event
 when 'ending' then n.effective>now() and n.effective::date-current_date=n.days
  and (n.days=0 or policy->'lead_days' @> to_jsonb(n.days))
  and (select count(*)=n.quantity and md5(string_agg(x.target,',' order by x.target))=split_part(n.occurrence,'/',5)
    from jsonb_to_recordset(ls.terms) x(sku text,ends timestamptz,target text) where x.sku=n.product and x.ends=n.effective)
 when 'payment review' then coalesce((ls.holds->n.product->>'attention')::boolean,false)
 when 'still pending' then policy->'follow_days' @> to_jsonb(n.days) and exists(select from tw_terms_v2.incidents i
  where i.subject=n.subject and i.resource=n.product and i.closed is null and i.started=n.effective and i.paused is null)
 when 'over capacity' then exists(select from tw_terms_v2.incidents i where i.subject=n.subject and i.resource=n.product and i.closed is null and i.started=n.effective)
 when 'workspace paused' then exists(select from tw_terms_v2.incidents i where i.subject=n.subject and i.resource='base' and i.closed is null and i.started=n.effective)
 when 'restored' then not exists(select from tw_terms_v2.incidents i where i.subject=n.subject and i.resource=n.product and i.closed is null)
 when 'seat allowance changed' then n.quantity=ls.seats
 when 'expired' then not exists(select from tw_terms_v2.reminders later where later.subject=n.subject and later.product=n.product
  and later.id>n.id and later.event in ('activated','extended','restored'))
 else exists(select from jsonb_to_recordset(ls.terms) x(sku text,ends timestamptz) where x.sku=n.product and x.ends=n.effective)
 end
$$;
revoke all on function tw_terms_v2.current_notice from public,anon,authenticated,service_role;

create function public.tw_notices_v1(p jsonb) returns jsonb language plpgsql security definer
set search_path=pg_catalog,tw_terms_v2,pg_temp as $$
declare
 s uuid:=(p->>'scope')::uuid; a uuid:=(p->>'actor')::uuid; op text:=p->>'op'; medium text:=p->>'channel';
 policy jsonb:=p->'policy'; dest text:=p->>'endpoint'; contact text; pair record;
 c notice_consent; job notice_attempts; n reminders; outcome text:=p->>'outcome';
token text:=current_setting('request.headers',true)::jsonb->>'x-tw-collection';
begin
 if token is null or length(token)<>64 or not exists(select from tw_collection.verifier where fingerprint=sha256(convert_to(token,'UTF8')))
 then raise insufficient_privilege;end if;
 if op='due' then
  -- Never replay an uncertain submission. Age abandoned leases into operator review.
  update notice_attempts set state='uncertain' where state='sending' and started<now()-interval '3 minutes';
  update notice_attempts j set state='cancelled' where j.state='retry' and
    (j.started<now()-interval '24 hours' or not exists(select from notice_consent d where d.id=j.consent and d.stopped is null));
  return (select coalesce(jsonb_agg(x.subject),'[]') from (
   select d.subject from notice_consent d join reminders r on r.subject=d.subject and r.recorded>=d.since and r.recorded>now()-interval '24 hours'
   left join notice_attempts j on j.consent=d.id and j.reminder=r.id
   where d.stopped is null and (j.id is null or (j.state='retry' and j.next_at<=now()))
   group by d.subject order by min(r.recorded),d.subject limit 4) x);
 end if;
 if s is null then raise insufficient_privilege;end if;
 perform pg_advisory_xact_lock(hashtextextended('notice/'||s,0));
 if op='finish' then
  if outcome is null or outcome not in ('accepted','retry','uncertain','failed','gone') then raise insufficient_privilege;end if;
  update notice_attempts j set state=case when outcome='retry' and (attempts>=4 or consent is null) then 'failed' else outcome end,
   next_at=case when outcome='retry' then now()+make_interval(mins=>(array[2,10,45,90])[attempts]) end
   where j.id=(p->>'id')::uuid and j.subject=s and j.lease=(p->>'lease')::uuid and state='sending' returning * into strict job;
  if outcome='gone' then update notice_consent set stopped=now() where id=job.consent and stopped is null;end if;
  return jsonb_build_object('result',job.state);
 end if;
 if policy->>'app' is distinct from 'talaworks' then raise insufficient_privilege;end if;
 if op='claim' then
  for pair in select d as pref,r as note from notice_consent d join reminders r on r.subject=d.subject and r.recorded>=d.since
   left join notice_attempts j on j.consent=d.id and j.reminder=r.id
   where d.subject=s and d.stopped is null and r.recorded>now()-interval '24 hours'
   and (j.id is null or (j.state='retry' and j.next_at<=now()))
   order by r.recorded,d.id limit 25 for update of d
  loop
   c:=pair.pref; n:=pair.note; contact:=address(s,c.actor);
   if contact is null or (c.channel='email' and contact<>c.destination)
    or (policy->>'scan')::boolean is not true or (policy->>(c.channel||'_enabled'))::boolean is not true
    or not exists(select from lifecycle_state ls where ls.subject=s and current_notice(n,ls,policy))
   then
    insert into notice_attempts(subject,actor,channel,consent,reminder,state) values(s,c.actor,c.channel,c.id,n.id,'cancelled')
    on conflict(consent,reminder) do update set state='cancelled' where notice_attempts.state='retry';
    continue;
   end if;
   insert into notice_attempts(subject,actor,channel,consent,reminder,state) values(s,c.actor,c.channel,c.id,n.id,'sending')
    on conflict(consent,reminder) do update set state='sending',attempts=notice_attempts.attempts+1,started=clock_timestamp(),
     lease=gen_random_uuid(),next_at=null where notice_attempts.state='retry' returning * into strict job;
   return jsonb_build_object('id',job.id,'lease',job.lease,'channel',c.channel,'destination',c.destination,
    'event',n.event,'product',n.product,'effective',n.effective,'quantity',n.quantity);
  end loop;
  return '{}'::jsonb;
 end if;
 contact:=address(s,a);
 if a is null or contact is null then raise insufficient_privilege;end if;
 if op='status' then
  return jsonb_build_object('email',exists(select from notice_consent where subject=s and actor=a and channel='email' and stopped is null and destination=contact),
   'push',exists(select from notice_consent where subject=s and actor=a and channel='push' and stopped is null and destination=dest),
   'devices',(select count(*) from notice_consent where subject=s and actor=a and channel='push' and stopped is null),
   'history',(select coalesce(jsonb_agg(to_jsonb(h) order by started desc),'[]') from
    (select channel,state,attempts,started,reminder is null as test from notice_attempts where actor=a and subject=s order by started desc limit 10) h));
 end if;
 if medium is null or medium not in ('email','push') then raise insufficient_privilege;end if;
 if medium='email' then dest:=contact;end if;
 if op in ('off','clear') then
  update notice_consent set stopped=now() where subject=s and actor=a and channel=medium and stopped is null
   and (medium='email' or op='clear' or destination=dest);
  return '{}'::jsonb;
 end if;
 if (policy->>(medium||'_enabled'))::boolean is not true or dest is null or length(dest)>2048 then raise insufficient_privilege; end if;
 if op='test' then
  perform pg_advisory_xact_lock(hashtextextended('test/'||a,0));
  if exists(select from notice_attempts where actor=a and channel=medium and reminder is null and started>now()-interval '10 minutes')
   or (select count(*) from notice_attempts where actor=a and channel=medium and reminder is null and started>now()-interval '1 day')>=3
  then return jsonb_build_object('result','limited');end if;
  insert into notice_attempts(subject,actor,channel,state) values(s,a,medium,'sending') returning * into job;
  return jsonb_build_object('id',job.id,'lease',job.lease,'channel',medium,'destination',dest,'event','test');
 elsif op='on' then
  if medium='push' then
   perform pg_advisory_xact_lock(hashtextextended('push/'||dest,0));
   update notice_consent set stopped=now() where channel='push' and destination=dest and actor<>a and stopped is null;
  else
   update notice_consent set stopped=now() where channel='email' and subject=s and actor=a and destination<>dest and stopped is null;
  end if;
  if not exists(select from notice_consent where subject=s and actor=a and channel=medium and destination=dest and stopped is null) then
   if (select count(*) from notice_consent where subject=s and actor=a and channel=medium and stopped is null)>=8 then raise exception 'Device limit';end if;
   insert into notice_consent(subject,actor,channel,destination) values(s,a,medium,dest);
  end if;
  return '{}'::jsonb;
 end if;
 raise insufficient_privilege;
end $$;
revoke all on function public.tw_notices_v1 from public,anon,authenticated,service_role;
grant execute on function public.tw_notices_v1 to anon;
