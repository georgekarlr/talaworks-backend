-- Private projections only. No destructive action and no content writes.
create table tw_terms_v2.lifecycle_state(
 subject uuid primary key, checked timestamptz not null, evidence timestamptz not null,
 terms jsonb not null, seats int, holds jsonb not null
);
create table tw_terms_v2.incidents(
 id bigint generated always as identity primary key, subject uuid not null, resource text not null,
 started timestamptz not null, original_due timestamptz not null, due timestamptz not null,
 paused timestamptz, credit interval not null default '0', excess bigint not null,
 revision bigint not null, closed timestamptz, impact jsonb
);
create unique index continuous_case on tw_terms_v2.incidents(subject,resource) where closed is null;
create index open_deadline on tw_terms_v2.incidents(due) where closed is null;
create table tw_terms_v2.reminders(
 id bigint generated always as identity primary key, subject uuid not null, event text not null,
 product text not null, occurrence text not null, effective timestamptz, quantity int, days int,
 recorded timestamptz not null default clock_timestamp(), unique(subject,occurrence)
);
create index recent_reminders on tw_terms_v2.reminders(subject,id desc);
create table tw_terms_v2.keep_choices(
 subject uuid, resource text, item uuid, actor uuid not null, keep boolean not null,
 changed timestamptz not null default now(), primary key(subject,resource,item)
);
alter table tw_terms_v2.lifecycle_state enable row level security;
alter table tw_terms_v2.incidents enable row level security;
alter table tw_terms_v2.reminders enable row level security;
alter table tw_terms_v2.keep_choices enable row level security;
revoke all on tw_terms_v2.lifecycle_state,tw_terms_v2.incidents,tw_terms_v2.reminders,tw_terms_v2.keep_choices from public,anon,authenticated,service_role;

create function tw_terms_v2.review_items(s uuid)
returns table(resource text,item uuid,created timestamptz,bytes bigint,kind text)
language sql stable set search_path='' as $$

 select 'files',f.id,f.created_at,f.bytes,'Private file'
 from tw_attachment_http_private.owner_files_v1 f join tw_identity.organizations o on o.id=f.org_id and o.owner_id=f.uploader
 where f.org_id=s and f.state='stored'
 union all
 select 'db',d.id,d.created_at,tw_identity.database_quota_row_bytes_v1(to_jsonb(d)),'Owner draft'
 from tw_identity.data_submissions d join tw_identity.organizations o on o.id=d.org_id and o.owner_id=d.applicant_id
 where d.org_id=s and d.status='draft' and d.replaces_id is null and d.retry_of is null
 and not exists(select from tw_identity.attachment_reservations r where r.submission_id=d.id)
 and not exists(select from tw_identity.data_submissions m where m.replaces_id=d.id or m.retry_of=d.id)

$$;
revoke all on function tw_terms_v2.review_items from public,anon,authenticated,service_role;

create function public.tw_lifecycle_v1(p jsonb) returns jsonb language plpgsql security definer
set search_path=pg_catalog,tw_terms_v2,pg_temp set timezone='Asia/Manila' as $$
declare
 s uuid:=(p->>'scope')::uuid; who uuid:=(p->>'actor')::uuid; act text:=p->>'op';
 stamp timestamptz; service jsonb:=p->'service'; rules jsonb:=service->'policy';
 evidence timestamptz:=(service->>'asOf')::timestamptz; holds jsonb:=service->'holds';
 before_row lifecycle_state; terms jsonb; term record; difference int; product_key text;
 base_end timestamptz; paid_through timestamptz; lapse_at timestamptz; seats_now int; seated bigint;
 fu bigint; du bigint; fc bigint; dc bigint; allocated bigint:=0; role_name text:='owner';
 summary jsonb:='[]'; notices jsonb; inventory jsonb; candidate jsonb; total bigint; rank_no bigint;
 r text; held jsonb; used bigint; cap bigint; excess_now bigint; c incidents; active_case boolean;
 trigger_time timestamptz; grace_end timestamptz; protected_until timestamptz; preview boolean;
token text:=current_setting('request.headers',true)::jsonb->>'x-tw-collection'; boss uuid;
begin
 if token is null or length(token)<>64 or not exists(select from tw_collection.verifier where fingerprint=sha256(convert_to(token,'UTF8')))
 then raise insufficient_privilege;end if;
 if act='next' then
  return (select coalesce(jsonb_agg(k.id),'[]') from (
    select a.id from tw_identity.organizations a left join lifecycle_state l on l.subject=a.id
    where a.status='active' and exists(select from tw_identity.organization_database_quota_v1 q where q.org_id=a.id and q.enforcement_enabled) and (l.checked is null or l.checked<now()-interval '30 minutes')
    order by l.checked nulls first,a.id limit 6) k);
 end if;
 if s is null or act is null or act not in ('scan','read','keep') or (act<>'scan' and who is null)
 then raise insufficient_privilege;end if;
 perform pg_advisory_xact_lock(hashtextextended('lifecycle:'||s,0));
 stamp:=clock_timestamp();
 select * into before_row from lifecycle_state where subject=s;
 if rules->>'app' is distinct from 'talaworks' or evidence is null or evidence<stamp-interval '90 seconds'
 or evidence>stamp+interval '30 seconds' or evidence<before_row.evidence or jsonb_typeof(holds) is distinct from 'object'
 then raise exception 'Refresh payment protection'; end if;
 if act='scan' and not (rules->>'scan')::boolean then return '{}'::jsonb;end if;

 select o.owner_id into strict boss from tw_identity.organizations o join tw_identity.memberships m
 on m.org_id=o.id and m.principal_id=o.owner_id and m.status='active' where o.id=s and o.status='active';
 if act<>'scan' and who<>boss then
  if exists(select from tw_team.contacts t where t.org=s and t.member=who and t.owner_id=boss
          and 'alerts'=any(t.rights) and tw_team.eligible(t)) then role_name:='contact';
  elsif act='read' and tw_billing_private.access_v1(s,who) is not null then
    return jsonb_build_object('role','staff','access',tw_billing_private.access_v1(s,who),
      'ends',(select ends_at from tw_billing_private.annual_term_v1(s)),
      'rank',(select position_no from tw_billing_private.roster_v1(s) where principal=who));
  else raise insufficient_privilege; end if;
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('target',target,'ends',through_at,'sku',sku)),'[]'),
   max(through_at) filter(where sku='TW_ANNUAL'),max(through_at) filter(where sku<>'TW_ANNUAL'),
   count(*) filter(where sku='TW_STAFF'),
   1000000000+count(*) filter(where sku='TW_STORAGE')*1000000000000,
   1000000000+count(*) filter(where sku='TW_DATABASE')*1000000000
 into terms,base_end,paid_through,seats_now,fc,dc
 from tw_terms_v2.units(s,stamp) where through_at>stamp;
 if base_end is null then
  lapse_at:=tw_billing_private.last_subscription_end_v1(s);
  seats_now:=0;
 end if;
 select count(*) into seated from tw_billing_private.roster_v1(s);
 if before_row.seats<>seats_now then
  insert into reminders(subject,event,product,occurrence,effective,quantity)
   values(s,'seat allowance changed','TW_STAFF','seats/'||stamp,stamp,seats_now);
 end if;
 select used_bytes+reserved_bytes into strict du from tw_identity.organization_database_quota_v1 where org_id=s and enforcement_enabled;
 select coalesce(sum(quota_bytes),0) into allocated from tw_identity.attachment_destinations where org_id=s and mode='talaworks_managed';
 select allocated+coalesce(sum(bytes),0) into fu from tw_attachment_http_private.owner_files_v1 where org_id=s and state<>'removed';

 if fu is null or du is null or fc is null or dc is null or least(fu,du,fc,dc)<0 then raise exception 'Incomplete metering';end if;
 preview:=(rules->>'preview')::boolean and role_name='owner' and act<>'scan';
 if act='keep' then
  if not preview or jsonb_typeof(p->'keep') is distinct from 'boolean' or not exists(
   select from review_items(s) x where x.resource=p->>'resource' and x.item=(p->>'item')::uuid)
   then raise insufficient_privilege;end if;
  insert into keep_choices(subject,resource,item,actor,keep) values(s,p->>'resource',(p->>'item')::uuid,who,(p->>'keep')::boolean)
   on conflict(subject,resource,item) do update set actor=excluded.actor,keep=excluded.keep,changed=stamp;
 end if;
 -- Compare actual coverage rather than QR creation. A new expiry supersedes earlier reminders.
 for term in select sku,ends,count(*)::int qty,string_agg(target,',' order by target) keys
   from jsonb_to_recordset(terms) x(sku text,ends timestamptz,target text) group by sku,ends
 loop
  difference:=term.ends::date-stamp::date;
  if rules->'lead_days' @> to_jsonb(difference) or difference=0 then
   insert into reminders(subject,event,product,occurrence,effective,quantity,days)
   values(s,'ending',term.sku,concat_ws('/','ending',term.sku,term.ends,difference,md5(term.keys)),term.ends,term.qty,difference)
   on conflict do nothing;
  end if;
 end loop;
 if before_row.subject is not null then
  insert into reminders(subject,event,product,occurrence,effective,quantity)
  select s,event,sku,concat_ws('/',event,sku,ends,md5(string_agg(target,',' order by target)),before_row.checked),ends,count(*)::int
  from (
    select coalesce(n.sku,b.sku) sku,coalesce(n.target,b.target) target,coalesce(n.ends,b.ends) ends,
    case when b.target is null then 'activated' when n.target is null and b.ends<=stamp then 'expired'
      when n.target is null then 'coverage changed' when n.ends>b.ends then 'extended' else 'coverage changed' end event
    from jsonb_to_recordset(before_row.terms) b(sku text,ends timestamptz,target text)
    full join jsonb_to_recordset(terms) n(sku text,ends timestamptz,target text) using(target,sku)
    where n.ends is distinct from b.ends
  ) changes group by event,sku,ends on conflict do nothing;
 end if;
 for product_key in select key from jsonb_each(holds) where (value->>'attention')::boolean loop
  insert into reminders(subject,event,product,occurrence,effective)
   values(s,'payment review',product_key,'review/'||product_key||'/'||(holds->product_key->>'since'),stamp) on conflict do nothing;
 end loop;
 foreach r in array array['base','files','db'] loop
  product_key:=case r when 'base' then 'TW_ANNUAL' when 'files' then 'TW_STORAGE' else 'TW_DATABASE' end;
  held:=coalesce(holds->product_key,holds->'unknown');
  used:=case r when 'files' then fu when 'db' then du else 0 end;
  cap:=case r when 'files' then fc when 'db' then dc else 0 end;
  excess_now:=greatest(0,used-cap);
  active_case:=case when r='base' then lapse_at is not null else excess_now>0 end;
  select * into c from incidents where subject=s and resource=r and closed is null for update;
  if not active_case and c.id is not null then
   update incidents set closed=stamp,excess=0 where id=c.id;
   insert into reminders(subject,event,product,occurrence,effective) values(s,'restored',r,'restored/'||c.id,stamp);
   c:=null;
  elsif active_case then
   trigger_time:=coalesce(c.started,case when r='base' then lapse_at else stamp end);
   grace_end:=trigger_time+case when r='base' then make_interval(days=>(rules->>'lapse')::int)
      else make_interval(months=>(rules->>r)::int) end;
   if c.id is null then
    insert into incidents(subject,resource,started,original_due,due,excess,revision)
     values(s,r,trigger_time,grace_end,grace_end,excess_now,(rules->>'revision')::bigint) returning * into c;
    insert into reminders(subject,event,product,occurrence,effective)
     values(s,case when r='base' then 'workspace paused' else 'over capacity' end,r,'opened/'||c.id,trigger_time);
   end if;
   if held is not null and c.paused is null then
    c.paused:=greatest(trigger_time,coalesce(before_row.checked,trigger_time),least(stamp,(held->>'since')::timestamptz));
   elsif held is null and c.paused is not null then
    c.credit:=c.credit+(stamp-c.paused); c.paused:=null;
   end if;
   update incidents set excess=excess_now,due=greatest(c.due,grace_end),paused=c.paused,credit=c.credit,
     revision=(rules->>'revision')::bigint where id=c.id returning * into c;
   difference:=stamp::date-c.started::date;
   if rules->'follow_days' @> to_jsonb(difference) then
    insert into reminders(subject,event,product,occurrence,effective,days)
     values(s,'still pending',r,'follow/'||c.id||'/'||difference,c.started,difference) on conflict do nothing;
   end if;
  end if;
  protected_until:=case when c.id is not null and c.paused is null then
    greatest(c.due+c.credit,case when r='base' then paid_through end) end;
  inventory:=null; total:=0;
  if preview and r<>'base' then
   with choices as (
    select x.*,coalesce(k.keep,false) keep from review_items(s) x left join keep_choices k
     on k.subject=s and k.resource=r and k.item=x.item where x.resource=r and x.bytes>0
   ), ranked as (
    select *,coalesce(sum(bytes) filter(where not keep) over(order by keep,created,item rows between unbounded preceding and 1 preceding),0) prior
    from choices
   ), marked as (
    select *,not keep and prior<excess_now selected,row_number() over(order by keep,created,item) pos from ranked
   )
   select coalesce(jsonb_agg(to_jsonb(m)-'prior' order by pos) filter(where pos<=100),'[]'),
    coalesce(sum(bytes) filter(where selected),0),count(*) into inventory,total,rank_no from marked m;
   if c.id is not null then
    update incidents set impact=jsonb_build_object('observed',stamp,'bytes',total,'eligible',rank_no,'shortfall',greatest(0,excess_now-total)) where id=c.id;
   end if;
  end if;
  summary:=summary||jsonb_build_object('resource',r,'used',used,'capacity',cap,'excess',excess_now,
    'started',c.started,'review',protected_until,'hold',held,'items',inventory,'potential',total,
    'count',case when inventory is not null then rank_no end,'shortfall',greatest(0,excess_now-total));
 end loop;
 insert into lifecycle_state values(s,stamp,evidence,terms,seats_now,holds) on conflict(subject) do update
 set checked=stamp,evidence=excluded.evidence,terms=excluded.terms,seats=excluded.seats,holds=excluded.holds;
 if act='scan' then return '{}'::jsonb;end if;
 select coalesce(jsonb_agg(to_jsonb(z) order by id desc),'[]') into notices from (
   select id,event,product,effective,quantity,days,recorded from reminders where subject=s order by id desc limit 30
 ) z;
 return jsonb_build_object('role',role_name,'checked',stamp,'resources',summary,'notices',notices,
  'allocated',allocated,'seats',seats_now,'staff',seated,'holds',holds,'preview',preview,
  'terms',(select coalesce(jsonb_agg(to_jsonb(u) order by ends),'[]') from (
    select sku,ends,count(*) quantity from jsonb_to_recordset(terms) t(sku text,ends timestamptz) group by sku,ends
  ) u));
end $$;
revoke all on function public.tw_lifecycle_v1 from public,anon,authenticated,service_role;
grant execute on function public.tw_lifecycle_v1 to anon;
