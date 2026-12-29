-- Optional policy hint for staff. No change to file access, grants or billing.
set local lock_timeout='2s';
do $patch$
declare fn regprocedure:='tw_identity.case_activity_v1(jsonb)'::regprocedure; ddl text;
begin
 select pg_get_functiondef(oid) into strict ddl from pg_proc
 where oid=fn and md5(prosrc)='e6d84f80b708fa2f06a70a7e43c05bf2' and prosecdef
   and prolang=(select oid from pg_language where lanname='plpgsql');
 ddl:=replace(ddl,$old$begin
 if a is null or o is null or g is null$old$,$new$ include_policy boolean:=p_input ? 'includeOutputPolicy';
begin
 if include_policy then
  if (p_input->'includeOutputPolicy') is distinct from 'true'::jsonb
    or (p_input->>'timeline') is distinct from 'staff'
    or coalesce(cmd,'') not in ('read','send','appointment') or octet_length(p_input::text)>7500
  then raise exception 'Invalid output request' using errcode='22023';end if;
  p_input:=p_input-'includeOutputPolicy';
 end if;
 if a is null or o is null or g is null$new$);
 ddl:=replace(ddl,$old$ return jsonb_build_object('organizationId',o,'groupId',g,'submissionId',sid,'revision',r.revision,$old$,$new$ -- The case and stage were authorized above. This flag only controls a separate draft lookup.
 return (case when include_policy then jsonb_build_object('hasApprovalFiles',
   case when not mine and r.status='submitted' and role_name in ('Owner','Manager','Approver','Processor')
    and tw_identity.stage_access_v1(r,a)=2
   then exists(select 1 from tw_identity.stage_outputs_v1(r) x
      where x.org_id=o and x.group_id=g and x.rule_version=r.rule_version and x.policy<>'status_only')
   else false end) else '{}'::jsonb end)
  ||jsonb_build_object('organizationId',o,'groupId',g,'submissionId',sid,'revision',r.revision,$new$);
 execute ddl;
 if (select md5(prosrc) from pg_proc where oid=fn) is distinct from 'b509ce50ff62f53611d99b0e4b016f9b'
 then raise exception 'Unexpected activity function, review changes';end if;
end $patch$;
