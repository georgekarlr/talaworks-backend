create schema tw_team;
revoke all on schema tw_team from public,anon,authenticated,service_role;
create table tw_team.contacts(
 id uuid primary key default gen_random_uuid(), org uuid not null references tw_identity.organizations(id),
 owner_id uuid not null, member uuid, email text not null check(length(email) between 3 and 254),
 kind text not null check(kind in ('external','staff')), state text not null check(state in ('pending','active','revoked')),
 secret_hash text, expires timestamptz, created_by uuid not null, created timestamptz not null default now(),
 rights text[] not null default '{alerts,details,pricing}', revision integer not null default 1,
 approval text not null default 'always' check(approval in ('always','threshold','direct')),
 threshold_minor bigint check(threshold_minor>=0), order_limit bigint check(order_limit>=0), monthly bigint check(monthly>=0),
 last_seen timestamptz, check(approval<>'threshold' or threshold_minor is not null),
 check(state<>'active' or member is not null), check(member is distinct from owner_id)
);
create unique index contact_email on tw_team.contacts(org,email) where state<>'revoked';
create unique index contact_member on tw_team.contacts(org,member) where state='active';
create unique index contact_token on tw_team.contacts(secret_hash) where state='pending';
create table tw_team.requests(
 id uuid primary key default gen_random_uuid(), org uuid not null, owner_id uuid not null, actor uuid not null,
 contact uuid not null references tw_team.contacts(id), version int not null, ref text unique not null,
 snapshot jsonb not null, amount bigint not null check(amount>=100), expires timestamptz not null, created timestamptz not null default now(),
 state text not null check(state in ('waiting','approved','rejected','invalid','held','paid','cancelled')),
 reason text, decided timestamptz, reserved timestamptz, paid timestamptz, order_id text
);
create index request_scope on tw_team.requests(org,actor,state);
create table tw_team.events(
 id bigint generated always as identity primary key, org uuid not null, actor uuid not null,
 subject uuid, event text not null, prior jsonb, result jsonb, happened timestamptz not null default now()
);
create index team_history on tw_team.events(org,happened desc);
alter table tw_team.contacts enable row level security;
alter table tw_team.requests enable row level security;
alter table tw_team.events enable row level security;
revoke all on all tables in schema tw_team from public,anon,authenticated,service_role;

create function tw_team.email_for(who uuid) returns text language sql stable set search_path='' as $$
 select lower(trim(u.email)) from tw_identity.identities i join auth.users u on u.id::text=i.subject
 join tw_identity.principals a on a.id=i.principal_id and a.state='active'
 where i.principal_id=who and i.kind='native_tala' and i.status='active' and i.verified_at is not null
 and u.email_confirmed_at is not null and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now())
 order by i.verified_at desc limit 1
$$;
create function tw_team.eligible(c tw_team.contacts) returns boolean language sql stable set search_path='' as $$
 select coalesce(c.state='active' and c.email=tw_team.email_for(c.member)
 and exists(select from tw_identity.organizations o where o.id=c.org and o.owner_id=c.owner_id and o.status='active')
 and (c.kind='external' or tw_billing_private.access_v1(c.org,c.member)='active'),false)
$$;
create function tw_team.spending(target uuid,who uuid) returns bigint language sql stable set search_path='' as $$
 select coalesce(sum(amount),0)::bigint from tw_team.requests where org=target and actor=who and
 (state='held' or (state='paid' and date_trunc('month',paid at time zone 'Asia/Manila')=date_trunc('month',now() at time zone 'Asia/Manila')))
$$;
create function tw_team.seats(target uuid) returns int language sql stable set search_path='' as $$
 select count(*)::int from tw_team.contacts where org=target and kind='external'
 and (state='active' or (state='pending' and expires>now()))
$$;
create function tw_team.describe_contact(c tw_team.contacts) returns jsonb language sql stable set search_path='' as $$
 select (to_jsonb(c)-'secret_hash')||jsonb_build_object(
 'status',case when c.state='pending' and c.expires<=now() then 'expired'
  when c.state='active' and not tw_team.eligible(c) then 'suspended' else c.state end,
 'spent',tw_team.spending(c.org,c.member))
$$;
create function tw_team.audit_contact() returns trigger language plpgsql security definer set search_path='' as $$
declare who uuid:=nullif(current_setting('tw.team_actor',true),'')::uuid;
begin
 insert into tw_team.events(org,actor,subject,event,prior,result)
 values(new.org,coalesce(who,new.owner_id),new.id,'contact_'||new.state,
  (to_jsonb(old)-'secret_hash'),(to_jsonb(new)-'secret_hash'));
 if tg_op='UPDATE' then
  update tw_team.requests set state='invalid',reason='Billing authority changed' where contact=new.id and state in ('approved','waiting');
 end if;
 return new;
end $$;
create trigger track_billing_contact after insert or update of revision on tw_team.contacts for each row execute function tw_team.audit_contact();
create function tw_team.ownership_change() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if old.owner_id is distinct from new.owner_id then
  perform set_config('tw.team_actor',old.owner_id::text,true);
  update tw_team.contacts set state='revoked',secret_hash=null,revision=revision+1 where org=new.id and state<>'revoked';
 end if;
 return new;
end $$;
create trigger invalidate_billing_contacts after update of owner_id on tw_identity.organizations for each row execute function tw_team.ownership_change();

create function tw_team.manage(target uuid,who uuid,boss uuid,d jsonb,cap int) returns jsonb language plpgsql set search_path='' as $$
declare act text:=d->>'op'; mail text:=lower(trim(d->>'email')); account uuid; c tw_team.contacts; before_count int;
 flags text[]; fingerprint text:=d->>'digest'; is_owner boolean:=who=boss;
begin
 if act in ('invite','resend','accept') and coalesce(fingerprint,'') !~ '^[a-f0-9]{64}$' then raise insufficient_privilege; end if;
 if cap is null or cap not between 0 and 1000 then raise exception 'Policy unavailable';end if;
 before_count:=tw_team.seats(target);
 if act='accept' then
  select * into strict c from tw_team.contacts where org=target and owner_id=boss and state='pending'
    and secret_hash=fingerprint and expires>now() for update;
  if c.email is distinct from tw_team.email_for(who) or who=boss or before_count>cap then raise insufficient_privilege; end if;
  update tw_team.contacts set member=who,state='active',secret_hash=null,expires=null,revision=revision+1 where id=c.id;
 elsif act in ('invite','staff') then
  if act='staff' then
   account:=(d->>'member')::uuid;
   if not is_owner or account=boss or tw_billing_private.access_v1(target,account) is distinct from 'active' then raise insufficient_privilege; end if;
   mail:=tw_team.email_for(account);
  elsif before_count>=cap then raise exception 'Contact limit reached';end if;
  if mail is null or mail !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'
    or mail=tw_team.email_for(boss) or mail=tw_team.email_for(who) then raise insufficient_privilege; end if;
  update tw_team.contacts set state='revoked',secret_hash=null,revision=revision+1 where org=target and email=mail and state='pending' and expires<=now();
  insert into tw_team.contacts(org,owner_id,member,email,kind,state,secret_hash,expires,created_by)
   values(target,boss,account,mail,case when act='staff' then 'staff' else 'external' end,
   case when act='staff' then 'active' else 'pending' end,fingerprint,case when act='invite' then now()+interval '7 days' end,who);
 else
  select * into strict c from tw_team.contacts where org=target and owner_id=boss and id=(d->>'contact')::uuid
   and revision=(d->>'version')::int and state<>'revoked' for update;
  if c.member=who or (not is_owner and (c.created_by<>who or c.kind<>'external')) then raise insufficient_privilege;end if;
  if act='revoke' then
   update tw_team.contacts set state='revoked',secret_hash=null,revision=revision+1 where id=c.id;
  elsif act='resend' and c.state='pending' then
   if before_count+(case when c.expires<=now() then 1 else 0 end)>cap then raise exception 'Limit reached'; end if;
   update tw_team.contacts set expires=now()+interval '7 days',secret_hash=fingerprint,revision=revision+1 where id=c.id;
  elsif act='convert' and is_owner and c.kind='staff' and before_count<cap then
   update tw_team.contacts set kind='external',revision=revision+1 where id=c.id;
  elsif act='rights' and is_owner and c.state='active' then
   select array(select distinct value from jsonb_array_elements_text(d->'rights')) into flags;
   if not flags <@ array['alerts','details','pricing','history','invoice','download','profile','cart','qr','new','extend','capacity','contacts']::text[]
    or array_position(flags,null) is not null then raise insufficient_privilege;end if;
   update tw_team.contacts set rights=flags,approval=d->>'approval',threshold_minor=(d->>'threshold')::bigint,
    monthly=(d->>'monthly')::bigint,order_limit=(d->>'maximum')::bigint,revision=revision+1 where id=c.id;
  else raise insufficient_privilege;end if;
 end if;
 return jsonb_build_object('ok',true);
end $$;

create function tw_team.check_order(c tw_team.contacts,s jsonb) returns void language plpgsql set search_path='' as $$
declare price jsonb:=s->'price'; amount bigint:=(price->>'totalMinor')::bigint; spans jsonb;
begin
 if not tw_team.eligible(c) or c.revision is distinct from (s->>'version')::int
  or c.member::text is distinct from s->>'actor' or not c.rights @> array['pricing','qr','details']
  or amount is null or amount<100 or price->>'app' is distinct from 'talaworks'
  or (s->>'until')::bigint<=extract(epoch from clock_timestamp())
  or not exists(select from tw_collection.billing_profiles b join tw_identity.organizations o on o.id=b.org_id
   where b.org_id=c.org and b.revision=(s->'buyer'->>'revision')::int and o.name=s->'buyer'->>'organization' for share of b)
  or (s->>'revision'<>'0' and not exists(select from tw_terms_v2.carts t where t.scope=c.org
   and t.revision=(s->>'revision')::bigint and t.entries=price->'entries'
   and t.changed+make_interval(days=>(s->>'days')::int)>clock_timestamp() for share))
  or exists(select from jsonb_array_elements(price->'lines') x
    where not ((x->>'action')=any(c.rights)) or (x->>'sku'<>'TW_ANNUAL' and not 'capacity'=any(c.rights)))
  or (c.order_limit is not null and amount>c.order_limit)
  or (c.monthly is not null and amount+tw_team.spending(c.org,c.member)>c.monthly)
 then raise insufficient_privilege;end if;
 spans:=tw_terms_v2.cart_spans(c.org,statement_timestamp(),price->'lines');
 if (select jsonb_agg(x->'through' order by n) from jsonb_array_elements(spans) with ordinality a(x,n))
 is distinct from (select jsonb_agg(x->'through' order by n) from jsonb_array_elements(s->'spans') with ordinality a(x,n))
 then raise exception 'Coverage changed';end if;
end $$;

create function tw_team.purchase(target uuid,who uuid,boss uuid,d jsonb) returns jsonb language plpgsql set search_path='' as $$
declare act text:=d->>'op'; snap jsonb:=d->'snapshot'; c tw_team.contacts; r tw_team.requests;
 due bigint; outcome text; note text:=trim(d->>'reason'); expiry timestamptz;
begin
 if act='submit' then
  select * into strict c from tw_team.contacts where org=target and member=who and state='active' for update;
  perform tw_team.check_order(c,snap);
  due:=(snap->'price'->>'totalMinor')::bigint;
  expiry:=to_timestamp((snap->>'until')::bigint);
  if expiry>clock_timestamp()+interval '10 minutes' or expiry is null or (snap->>'ref') !~ '^[a-f0-9]{64}$' then raise insufficient_privilege; end if;
  outcome:=case when c.approval='direct' or (c.approval='threshold' and due<=c.threshold_minor) then 'approved' else 'waiting' end;
  insert into tw_team.requests(org,owner_id,actor,contact,version,ref,snapshot,amount,expires,state)
   values(target,boss,who,c.id,c.revision,snap->>'ref',snap,due,expiry,outcome) returning * into r;
 else
  select * into strict r from tw_team.requests where id=(d->>'request')::uuid and org=target and owner_id=boss for update;
  select * into strict c from tw_team.contacts where id=r.contact and member=r.actor and org=target for update;
  if act='resume' and r.state='held' and who=r.actor and tw_team.eligible(c) and 'qr'=any(c.rights)
   and c.revision=r.version then return jsonb_build_object('snapshot',r.snapshot);end if;
  if r.expires<=clock_timestamp() or r.version<>c.revision then raise insufficient_privilege;end if;
  if act in ('approve','reject') and who=boss and who<>r.actor and r.state='waiting' then
   if act='reject' and coalesce(length(note),0)<3 then raise exception 'Provide a reason';end if;
   if act='approve' then perform tw_team.check_order(c,r.snapshot);end if;
   outcome:=case when act='approve' then 'approved' else 'rejected' end;
   update tw_team.requests set state=outcome,reason=left(note,240),decided=now() where id=r.id;
  elsif act in ('reserve','inspect') and who=r.actor and r.state='approved' then
   perform tw_team.check_order(c,r.snapshot);
   if act='inspect' then return jsonb_build_object('snapshot',r.snapshot);end if;
   outcome:='held';
   update tw_team.requests set state='held',reserved=now() where id=r.id;
  else raise insufficient_privilege; end if;
 end if;
 insert into tw_team.events(org,actor,subject,event,result) values(target,who,r.id,'purchase_'||outcome,jsonb_build_object('amount',r.amount,'reason',left(note,240)));
 if outcome='held' then return jsonb_build_object('snapshot',r.snapshot);end if;
 return jsonb_build_object('ok',true,'state',outcome);
end $$;

create function tw_team.board(target uuid,who uuid,boss uuid,c tw_team.contacts) returns jsonb language plpgsql set search_path='' as $$
declare own boolean:=who=boss; items jsonb; members jsonb; activity jsonb; units jsonb;
begin
 if own or 'contacts'=any(c.rights) then
  select jsonb_agg(tw_team.describe_contact(t) order by t.created desc) into members from tw_team.contacts t
   where t.org=target and t.owner_id=boss and t.state<>'revoked' and (own or t.created_by=who);
 end if;
 if own then
  select jsonb_agg(to_jsonb(x)) into activity from (select e.event,e.actor,e.subject,e.happened from tw_team.events e
   where e.org=target order by e.id desc limit 40) x;
 end if;
 if own or 'details'=any(c.rights) then
  select jsonb_agg(jsonb_build_object('target',u.target,'sku',u.sku,'end',u.through_at) order by u.sku,u.through_at,u.target)
   into units from tw_terms_v2.units(target,now()) u;
 end if;
 if own or 'pricing'=any(c.rights) then
  select jsonb_agg(to_jsonb(x)) into items from
   (select r.id,r.actor,r.amount,r.expires,r.reason,r.created,r.order_id,
     case when r.state in ('waiting','approved') and r.expires<=now() then 'expired' else r.state end as status,
     case when own then r.snapshot->'buyer' end buyer,
     case when own then t.email end requester,
     r.snapshot->'price'->'lines' as lines,r.snapshot->'spans' as spans
    from tw_team.requests r join tw_team.contacts t on t.id=r.contact
    where r.org=target and r.owner_id=boss and (own or (r.contact=c.id and r.actor=who))
    order by (r.state in ('waiting','approved') and r.expires>now()) desc,r.created desc limit 60) x;
 end if;
 return jsonb_build_object('owner',own,'me',case when not own then tw_team.describe_contact(c) end,'people',coalesce(members,'[]'),
   'used',case when own or 'contacts'=any(c.rights) then tw_team.seats(target) end,
   'units',coalesce(units,'[]'),'activity',coalesce(activity,'[]'),'requests',coalesce(items,'[]'));
end $$;

create function public.tw_billing_team(p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare token text:=current_setting('request.headers',true)::jsonb->>'x-tw-collection';
 who uuid; target uuid; boss uuid; team_name text; c tw_team.contacts;
 d jsonb:=p->'data'; act text:=d->>'op'; value jsonb; held jsonb; admin boolean; slot_limit int:=(p->>'cap')::int;
begin
 if token is null or length(token)<>64 or not exists(select from tw_collection.verifier where fingerprint=sha256(convert_to(token,'UTF8')))
 then raise insufficient_privilege;end if;
 who:=(p->>'actor')::uuid;
 if who is null or tw_team.email_for(who) is null then raise insufficient_privilege;end if;
 perform set_config('tw.team_actor',who::text,true);
 if act='mine' then
  return jsonb_build_object('roles',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'name',o.name,
    'available',tw_team.eligible(t),'staff',t.kind='staff','alerts','alerts'=any(t.rights)))
    from tw_team.contacts t join tw_identity.organizations o on o.id=t.org and o.owner_id=t.owner_id
    where t.member=who and t.state='active' and o.status='active' and t.email=tw_team.email_for(who)),'[]'::jsonb));
 end if;
 target:=(p->>'org')::uuid;
 select o.owner_id,o.name into strict boss,team_name from tw_identity.organizations o join tw_identity.memberships m on m.org_id=o.id
   and m.principal_id=o.owner_id and m.status='active' where o.id=target and o.status='active' for update of o;
 admin:=who=boss;
 begin
  if act='accept' then return tw_team.manage(target,who,boss,d,slot_limit); end if;
  if not admin then
   select * into strict c from tw_team.contacts t where t.org=target and t.owner_id=boss and t.state='active' and t.member=who for update;
   if not tw_team.eligible(c) then raise insufficient_privilege;end if;
   update tw_team.contacts set last_seen=now() where id=c.id and (last_seen is null or last_seen<now()-interval '1 minute');
  end if;
  if act='context' then
   select jsonb_agg(r.ref) into held from tw_team.requests r where r.org=target and r.owner_id=boss and r.state='held';
   return jsonb_build_object('owner',boss,'name',team_name,'admin',admin,'rights',c.rights,'version',c.revision,'refs',coalesce(held,'[]'));
  end if;
  if boss is distinct from (p->>'owner')::uuid or (not admin and c.revision is distinct from (p->>'version')::int) then raise insufficient_privilege; end if;
  if p->'states' is not null then
   with changed as (update tw_team.requests r set state=s.value->>'state',order_id=s.value->>'orderId',
    paid=case when s.value->>'state'='paid' then to_timestamp((s.value->>'paid')::bigint) end
    from jsonb_each(p->'states') s where r.org=target and r.owner_id=boss and r.ref=s.key and r.state='held'
    and s.value->>'state' in ('paid','cancelled') returning r.id,r.state)
    insert into tw_team.events(org,actor,subject,event) select target,who,id,'payment_'||state from changed;
  end if;
  if act='board' then return tw_team.board(target,who,boss,c);end if;
  if act in ('invite','resend','staff','convert','rights','revoke') and (admin or 'contacts'=any(c.rights)) then
    return tw_team.manage(target,who,boss,d,slot_limit);
  end if;
  if act in ('submit','inspect','approve','reject','reserve','resume') then return tw_team.purchase(target,who,boss,d);end if;
  if act='cart' and 'cart'=any(c.rights) and 'pricing'=any(c.rights) and 'details'=any(c.rights) then
    if d->'selection'->>'op'='add' and (not ((case when d->'selection'->>'target' is null then 'new' else 'extend' end)=any(c.rights))
      or (d->'selection'->>'sku'<>'TW_ANNUAL' and not 'capacity'=any(c.rights))) then raise insufficient_privilege;end if;
    return tw_terms_v2.cart(target,d->'selection');
  end if;
  if act in ('profile','save') and 'profile'=any(c.rights) then
   value:=tw_collection.billing_profile(jsonb_build_object('organization_id',target,'account_id',boss,
    'action',case when act='save' then 'save' else 'read' end,'profile',d->'profile'));
   if act='save' and value->'profile' is not null then
    insert into tw_team.events(org,actor,event,result) values(target,who,'profile_saved',jsonb_build_object('revision',value->'profile'->'revision'));
   end if;
   return value;
  end if;
  raise insufficient_privilege;
 exception when others then
  if admin or c.id is not null then
   insert into tw_team.events(org,actor,event) values(target,who,'denied_'||left(coalesce(act,'unknown'),32));
  end if;
  return jsonb_build_object('denied',true);
 end;
end $$;
revoke all on all functions in schema tw_team from public,anon,authenticated,service_role;
revoke all on function public.tw_billing_team from public,authenticated,service_role;
grant execute on function public.tw_billing_team to anon;
