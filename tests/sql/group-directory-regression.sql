\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'fixture'||i||'@example.invalid',now() from generate_series(1,6) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,6) i;
insert into tw_identity.principals(id) select id from auth.users;
insert into tw_identity.organizations(id,name,owner_id) values
 ('20000000-0000-4000-8000-000000000001','Fixture A','00000000-0000-4000-8000-000000000001'),
 ('20000000-0000-4000-8000-000000000002','Fixture B','00000000-0000-4000-8000-000000000006');
insert into tw_identity.memberships(org_id,principal_id,can_create_groups)
select '20000000-0000-4000-8000-000000000001',id,id in ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002') from auth.users where email<>'fixture6@example.invalid';
insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values ('20000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000006',true);
do $$
begin
 if has_function_privilege('anon','public.tw_c3_group_directory_list(uuid)','EXECUTE') then raise exception 'anonymous execute granted'; end if;
 if has_function_privilege('authenticated','tw_identity.group_directory_summary(uuid,uuid,uuid)','EXECUTE') then raise exception 'helper exposed'; end if;
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where ((n.nspname='public' and p.proname like 'tw_c3_group_directory_%') or (n.nspname='tw_identity' and p.proname like 'group_directory_%'))
    and has_function_privilege('service_role',p.oid,'EXECUTE'))
   then raise exception 'C3 service role execute granted';end if;
 end if;
 if has_table_privilege('authenticated','tw_identity.groups','SELECT,INSERT,UPDATE,DELETE') then raise exception 'direct grants exposed'; end if;
end $$;
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; otherorg uuid:='20000000-0000-4000-8000-000000000002';
 owner uuid:='00000000-0000-4000-8000-000000000001'; creator uuid:='00000000-0000-4000-8000-000000000002';
 manager uuid:='00000000-0000-4000-8000-000000000003'; viewer uuid:='00000000-0000-4000-8000-000000000004';
 outsider uuid:='00000000-0000-4000-8000-000000000006'; requestkey uuid:='30000000-0000-4000-8000-000000000001';
 g uuid; result jsonb; claims jsonb;
begin
 perform set_config('request.jwt.claims','{}',true);
 begin perform public.tw_c3_group_directory_list(org); raise exception 'missing session accepted'; exception when insufficient_privilege then null; end;
 claims:=jsonb_build_object('sub',viewer,'session_id','10000000-0000-4000-8000-000000000004');
 perform set_config('request.jwt.claims',claims::text,true);
 begin perform public.tw_c3_group_directory_create(org,'Forbidden',requestkey);raise exception 'member created group';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',creator,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 result:=public.tw_c3_group_directory_create(org,'Private group',requestkey);
 g:=(result->>'groupId')::uuid;
 if result->>'status'<>'paused' or result->>'myRole'<>'Owner' or (result->>'intakeAvailable')::boolean then raise exception 'unsafe defaults'; end if;
 if public.tw_c3_group_directory_create(org,'Private group',requestkey)->>'groupId'<>g::text then raise exception 'duplicate create';end if;
 begin perform public.tw_c3_group_directory_create(org,'Different name',requestkey);raise exception 'key conflict accepted';exception when unique_violation then null;end;
 begin perform public.tw_c3_group_directory_list(otherorg);raise exception 'cross tenant list';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 if jsonb_array_length(public.tw_c3_group_directory_list(org)->'groups')<>0 then raise exception 'org owner implicit group access';end if;
 begin perform public.tw_c3_group_directory_detail(org,g);raise exception 'org owner read group';exception when insufficient_privilege then null;end;
 begin perform public.tw_c2_revoke_member(org,creator);raise exception 'removed current group owner';exception when invalid_parameter_value then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',creator,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin perform public.tw_c3_group_directory_command(org,g,1,'assign_role',outsider,'Viewer');raise exception 'cross tenant grant';exception when insufficient_privilege then null;end;
 result:=public.tw_c3_group_directory_command(org,g,1,'assign_role',manager,'Manager');
 if (result->'group'->>'revision')::int<>2 then raise exception 'revision not bumped';end if;
 begin perform public.tw_c3_group_directory_command(org,g,1,'assign_role',viewer,'Viewer');raise exception 'stale revision accepted';exception when serialization_failure then null;end;
 begin perform public.tw_c3_group_directory_command(org,g,2,'assign_role',viewer,'Owner');raise exception 'owner preset accepted';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform public.tw_c3_group_directory_command(org,g,2,'assign_role',viewer,'Manager');raise exception 'manager escalation accepted';exception when insufficient_privilege then null;end;
 begin perform public.tw_c3_group_directory_command(org,g,2,'revoke_role',creator,null);raise exception 'manager removed owner';exception when invalid_parameter_value then null;end;
 result:=public.tw_c3_group_directory_command(org,g,2,'assign_role',viewer,'Viewer');
 if (result->'group'->>'revision')::int<>3 then raise exception 'delegation failed';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',viewer,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 result:=public.tw_c3_group_directory_detail(org,g);
 if jsonb_array_length(result->'members')<>1 or jsonb_array_length(result->'eligibleMembers')<>0 then raise exception 'viewer roster leaked';end if;
 begin perform public.tw_c3_group_directory_command(org,g,3,'assign_role',manager,'Viewer');raise exception 'viewer changed role';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',creator,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 result:=public.tw_c3_group_directory_command(org,g,3,'transfer_owner',manager,null);
 if result->'group'->>'ownerPrincipalId'<>manager::text or result->'group'->>'myRole'<>'Manager' then raise exception 'transfer failed';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 perform public.tw_c2_revoke_member(org,viewer);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 result:=public.tw_c3_group_directory_detail(org,g);
 if (result->'group'->>'revision')::int<>5 or jsonb_array_length(result->'members')<>2 then raise exception 'org revoke did not invalidate snapshot';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',viewer,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 begin perform public.tw_c3_group_directory_detail(org,g);raise exception 'revoked member read group';exception when insufficient_privilege then null;end;
 raise notice 'C3 directory authorization assertions passed';
end $$;
reset role;
do $$
begin
 if not exists(select 1 from tw_identity.audit where event='group_created' and subject_principal_id='00000000-0000-4000-8000-000000000002' and new_group_role='Owner' and group_revision=1) then raise exception 'creation audit missing';end if;
 if not exists(select 1 from tw_identity.audit where event='group_transfer_owner' and subject_principal_id='00000000-0000-4000-8000-000000000003' and previous_group_role='Manager' and new_group_role='Owner' and group_revision=4) then raise exception 'transfer audit missing';end if;
 if not exists(select 1 from tw_identity.audit where event='group_owner_demoted' and previous_group_role='Owner' and new_group_role='Manager' and group_revision=4) then raise exception 'former owner audit missing';end if;
 if not exists(select 1 from tw_identity.audit where event='group_role_revoked_by_org' and subject_principal_id='00000000-0000-4000-8000-000000000004' and previous_group_role='Viewer' and new_group_role is null and group_revision=5) then raise exception 'org revocation audit missing';end if;
end $$;
rollback;
