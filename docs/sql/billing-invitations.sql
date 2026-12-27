create or replace function public.tw_billing_team(p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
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
  return jsonb_build_object('invitations',coalesce((
   select jsonb_agg(jsonb_build_object('id',i.id,'org',o.id,'name',o.name,'version',i.revision,'expires',i.expires) order by i.created desc)
   from tw_team.contacts i join tw_identity.organizations o on o.id=i.org and o.owner_id=i.owner_id and o.status='active'
   where i.state='pending' and i.expires>now() and i.email=tw_team.email_for(who) and i.owner_id<>who),'[]'::jsonb),
   'notices',coalesce((
    select jsonb_agg(to_jsonb(a)) from (
     select o.name as organization,r.state as status,count(*) as count
      from tw_team.requests r join tw_identity.organizations o on o.id=r.org and o.status='active' and o.owner_id=r.owner_id
      join tw_team.contacts t on r.contact=t.id
      where (r.owner_id=who and r.state='waiting' and r.expires>now())
       or (r.actor=who and 'alerts'=any(t.rights) and tw_team.eligible(t) and
        ((r.state='approved' and r.expires>now()) or (r.state='rejected' and r.decided>now()-interval '1 day')))
      group by o.name,r.state order by o.name limit 20) a),'[]'::jsonb),
   'roles',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'name',o.name,
    'available',tw_team.eligible(t),'staff',t.kind='staff','alerts','alerts'=any(t.rights)))
    from tw_team.contacts t join tw_identity.organizations o on o.id=t.org and o.owner_id=t.owner_id
    where t.member=who and t.state='active' and o.status='active' and t.email=tw_team.email_for(who)),'[]'::jsonb));
 end if;
 target:=(p->>'org')::uuid;
 select o.owner_id,o.name into strict boss,team_name from tw_identity.organizations o join tw_identity.memberships m on m.org_id=o.id
   and m.principal_id=o.owner_id and m.status='active' where o.id=target and o.status='active' for update of o;
 admin:=who=boss;
 begin
  if act in ('acceptInbox','declineInbox') then
   select * into strict c from tw_team.contacts t where t.id=(d->>'invitation')::uuid and t.revision=(d->>'revision')::int
    and t.org=target and t.owner_id=boss and t.state='pending' and t.expires>now()
    and t.email=tw_team.email_for(who) and who<>boss for update;
   if act='declineInbox' then
    update tw_team.contacts set revision=revision+1,state='revoked',secret_hash=null where id=c.id;
    return jsonb_build_object('ok',true);
   end if;
   return tw_team.manage(target,who,boss,jsonb_build_object('op','accept','digest',c.secret_hash),slot_limit);
  end if;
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
