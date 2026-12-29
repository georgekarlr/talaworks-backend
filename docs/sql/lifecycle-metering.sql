-- Preserve the existing role checks, grants, search path and metered lifecycle.
-- Disabled or absent enforcement returns coverage and history without writing.
set local lock_timeout='2s';
do $migration$
declare f regprocedure:='public.tw_lifecycle_v1(jsonb)'::regprocedure; ddl text;
begin
 if (select md5(prosrc) from pg_proc where oid=f)='3006b2572ed0ba350d6e5c0096e780cb' then return;end if;
 select pg_get_functiondef(oid) into strict ddl from pg_proc where oid=f
   and md5(prosrc)='cc55ec7930272be6d6cffb0edf65f8fc' and prosecdef
   and prolang=(select oid from pg_language where lanname='plpgsql');
 ddl:=replace(ddl,$before$select count(*) into seated from tw_billing_private.roster_v1(s);$before$,$after$select count(*) into seated from tw_billing_private.roster_v1(s);
 select coalesce(sum(quota_bytes),0) into allocated from tw_identity.attachment_destinations where org_id=s and mode='talaworks_managed';
 -- An owner may open billing before quota enforcement starts. A missing
 -- meter must never authorize a keep change or resolve an existing incident.
 select used_bytes+reserved_bytes into du from tw_identity.organization_database_quota_v1 where org_id=s and enforcement_enabled;
 if not found then
  if act='scan' then return '{}'::jsonb; end if;
  if act<>'read' then raise exception 'Usage verification pending' using errcode='22023'; end if;
  preview:=false;
 else$after$);
 ddl:=replace(ddl,$before$ select used_bytes+reserved_bytes into strict du from tw_identity.organization_database_quota_v1 where org_id=s and enforcement_enabled;
 select coalesce(sum(quota_bytes),0) into allocated from tw_identity.attachment_destinations where org_id=s and mode='talaworks_managed';
 select allocated+$before$,$after$ select allocated+$after$);
 ddl:=replace(ddl,$before$ if act='scan' then return '{}'::jsonb;end if;
 select coalesce(jsonb_agg(to_jsonb(z)$before$,$after$ if act='scan' then return '{}'::jsonb;end if;
 end if; -- enabled meter only
 select coalesce(jsonb_agg(to_jsonb(z)$after$);
 ddl:=replace(ddl,$before$ return jsonb_build_object('role',role_name,'checked',stamp,$before$,$after$ return (case when du is null then jsonb_build_object('metering','pending') else '{}'::jsonb end)
 ||jsonb_build_object('role',role_name,'checked',stamp,$after$);
 execute ddl;
 if (select md5(prosrc) from pg_proc where oid=f) is distinct from '3006b2572ed0ba350d6e5c0096e780cb' then
  raise exception 'Unexpected lifecycle function after update';
 end if;
end $migration$;
