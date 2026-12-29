-- Apply atomically. Historical membership events keep NULL notes.
set local lock_timeout='2s';
do $guard$
begin
 if (select md5(prosrc) from pg_proc where oid='tw_identity.revoke_member(uuid,uuid)'::regprocedure) is distinct from '71fedb527e99674a7c0fabce15467411'
 or (select md5(prosrc) from pg_proc where oid='public.tw_c2_revoke_member(uuid,uuid)'::regprocedure) is distinct from '8719b28d5757b82b428ac01e9044b6f2'
 then raise exception 'Review revocation function drift'; end if;
end $guard$;

-- Reuse the exact reviewed visibility query. Cache its plan only, never rows or permissions.
do $patch$
declare fn regprocedure:='tw_identity.scoped_notice_feed_v1(uuid,text,uuid)'::regprocedure; src text; ddl text;
begin
 select prosrc,pg_get_functiondef(oid) into strict src,ddl from pg_proc
 where oid=fn and provolatile='s' and not prosecdef and prolang=(select oid from pg_language where lanname='sql');
 if md5(src)<>'2f55b405f84f9ab48a8301bfc01a2325' then raise exception 'Review notice query drift'; end if;
 execute replace(replace(ddl,' LANGUAGE sql', E' LANGUAGE plpgsql\n SET plan_cache_mode TO ''force_generic_plan'''),
  src,$prefix$
#variable_conflict use_column
begin
 -- A missing candidate can only yield an empty feed. Never infer access from this check.
 if p_scope='applicant' then
  if not exists(select from tw_identity.data_submissions s where s.applicant_id=a and s.status='submitted') then return;end if;
 elsif p_scope='staff' then
  if not exists(select from tw_identity.group_grants k
   join tw_identity.data_submissions s on s.org_id=k.org_id and s.group_id=k.group_id
   where k.org_id=p_org and k.principal_id=a and s.status='submitted' and s.applicant_id<>a) then return;end if;
 end if;
 return query
$prefix$||src||$suffix$;
end
$suffix$);
 if (select md5(prosrc) from pg_proc where oid=fn)<>'480e38b855e44972a1bb6e90c1635349' then raise exception 'Notice query update failed';end if;
end $patch$;

alter table tw_identity.audit add column revocation_note text,
 add constraint membership_note_only check (revocation_note is null or
  (event is not distinct from 'membership_revoked' and char_length(revocation_note) between 1 and 500
   and revocation_note ~ '[^[:space:]]')) not valid;

CREATE FUNCTION tw_identity.revoke_member(p_org uuid, p_target uuid, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor();
begin
 perform tw_identity.require_owner(p_org,a);
 if char_length(p_note)>500 then raise exception 'Invalid note length' using errcode='22023'; end if;
 if a=p_target or exists(select 1 from tw_identity.groups where org_id=p_org and owner_id=p_target) then raise exception 'Transfer ownership first' using errcode='22023'; end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,subject_principal_id,previous_group_role,new_group_role,group_revision)
 select a,p_org,'group_role_revoked_by_org',g.id,p_target,r.preset,null,g.revision+1
 from tw_identity.group_grants r join tw_identity.groups g on g.org_id=r.org_id and g.id=r.group_id
 where r.org_id=p_org and r.principal_id=p_target;
 update tw_identity.groups g set revision=g.revision+1 where g.org_id=p_org and exists(select 1 from tw_identity.group_grants r where r.org_id=p_org and r.group_id=g.id and r.principal_id=p_target);
 delete from tw_identity.group_grants where org_id=p_org and principal_id=p_target;
 update tw_identity.memberships set status='revoked',can_create_groups=false where org_id=p_org and principal_id=p_target and status='active';
 if not found then raise exception 'Member unavailable' using errcode='42501'; end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,revocation_note)
 values(a,p_org,'membership_revoked',p_target,nullif(regexp_replace(p_note,'^[[:space:]]+|[[:space:]]+$','','g'),''));
 update tw_billing_private.seat_preferences_v1 set priority=array_remove(priority,p_target),revision=revision+1,updated_at=clock_timestamp()
 where org_id=p_org and p_target=any(priority);
 return tw_identity.org_projection(p_org,a);
end $function$
;

-- Keep the legacy bodyless DELETE and existing callers on the same owner-only implementation.
create or replace function tw_identity.revoke_member(p_org uuid,p_target uuid) returns jsonb
language sql security definer set search_path to '' as $$
 select tw_identity.revoke_member(p_org,p_target,null::text)
$$;

create function public.tw_c2_revoke_member(p_org uuid,p_target uuid,p_note text) returns jsonb
language sql security invoker set search_path to '' as $$
 select tw_identity.revoke_member(p_org,p_target,p_note)
$$;

revoke all on function tw_identity.revoke_member(uuid,uuid,text), public.tw_c2_revoke_member(uuid,uuid,text)
 from public,anon,authenticated,service_role;
grant execute on function tw_identity.revoke_member(uuid,uuid,text), public.tw_c2_revoke_member(uuid,uuid,text)
 to authenticated;
notify pgrst,'reload schema';
