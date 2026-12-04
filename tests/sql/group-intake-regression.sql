\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'intake'||i||'@example.invalid',case when i=5 then null else now() end from generate_series(1,5) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,5) i;
insert into tw_identity.principals(id) select id from auth.users;
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users where email_confirmed_at is not null;
insert into tw_identity.organizations(id,name,owner_id) values ('20000000-0000-4000-8000-000000000001','Fixture','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id,can_create_groups)
select '20000000-0000-4000-8000-000000000001',id,true from auth.users where email in ('intake1@example.invalid','intake2@example.invalid','intake3@example.invalid');
do $$
begin
 if has_function_privilege('anon','public.tw_c3_group_intake_detail(uuid,uuid)','EXECUTE') or has_function_privilege('authenticated','tw_identity.native_applicant_eligible(uuid,uuid)','EXECUTE') then raise exception 'Intake function boundary failed';end if;
 if has_table_privilege('authenticated','tw_identity.group_applicants','SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('anon','tw_identity.group_intake_settings','SELECT,INSERT,UPDATE,DELETE') then raise exception 'Intake table boundary failed';end if;
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where ((n.nspname='public' and p.proname like 'tw_c3_group_intake_%') or
    (n.nspname='tw_identity' and p.proname in ('group_intake_detail','group_intake_command','native_applicant_eligible')))
   and has_function_privilege('service_role',p.oid,'EXECUTE'))
  or has_table_privilege('service_role','tw_identity.group_intake_settings','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
  or has_table_privilege('service_role','tw_identity.group_applicants','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
  then raise exception 'Intake service role boundary failed';end if;
 end if;
end $$;
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; g uuid; r jsonb;
 owner uuid:='00000000-0000-4000-8000-000000000001'; manager uuid:='00000000-0000-4000-8000-000000000002'; viewer uuid:='00000000-0000-4000-8000-000000000003'; applicant uuid:='00000000-0000-4000-8000-000000000004'; unverified uuid:='00000000-0000-4000-8000-000000000005';
begin
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 g:=(public.tw_c3_group_directory_create(org,'Intake fixture','30000000-0000-4000-8000-000000000001')->>'groupId')::uuid;
 r:=public.tw_c3_group_intake_detail(org,g);
 if r->>'eligibilityMode'<>'allowlist' or jsonb_array_length(r->'applicantPrincipalIds')<>0 or (r->>'intakeAvailable')::boolean then raise exception 'Unsafe default';end if;
 perform public.tw_c3_group_directory_command(org,g,1,'assign_role',manager,'Manager');
 perform public.tw_c3_group_directory_command(org,g,2,'assign_role',viewer,'Viewer');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',viewer,'session_id','10000000-0000-4000-8000-000000000003')::text,true);
 begin perform public.tw_c3_group_intake_detail(org,g);raise exception 'viewer read settings';exception when insufficient_privilege then null;end;
 begin perform public.tw_c3_group_intake_command(org,g,3,'update_intake','{"instructions":"","metadataFields":[]}');raise exception 'viewer wrote settings';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',manager,'session_id','10000000-0000-4000-8000-000000000002')::text,true);
 begin perform public.tw_c3_group_intake_command(org,g,2,'update_intake','{"instructions":"","metadataFields":[]}');raise exception 'stale revision accepted';exception when serialization_failure then null;end;
 r:=public.tw_c3_group_intake_command(org,g,3,'update_intake','{"instructions":"Details","metadataFields":[{"id":"40000000-0000-4000-8000-000000000001","label":"Reason","required":true,"type":"short_text"}]}');
 if (r->>'revision')::int<>4 or jsonb_array_length(r->'metadataFields')<>1 then raise exception 'intake update failed';end if;
 begin perform public.tw_c3_group_intake_command(org,g,4,'update_eligibility','{"mode":"open_authenticated","applicantPrincipalIds":[]}');raise exception 'missing scope confirmation accepted';exception when invalid_parameter_value then null;end;
 begin perform public.tw_c3_group_intake_command(org,g,4,'update_eligibility',jsonb_build_object('confirmScopeChange',true,'mode','allowlist','applicantPrincipalIds',jsonb_build_array(unverified)));raise exception 'unverified applicant accepted';exception when invalid_parameter_value then null;end;
 r:=public.tw_c3_group_intake_command(org,g,4,'update_eligibility',jsonb_build_object('confirmScopeChange',true,'mode','allowlist','applicantPrincipalIds',jsonb_build_array(applicant)));
 if (r->>'revision')::int<>5 or r->'applicantPrincipalIds'<>jsonb_build_array(applicant) or (r->>'intakeAvailable')::boolean then raise exception 'eligibility update failed';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','10000000-0000-4000-8000-000000000004')::text,true);
 begin perform public.tw_c3_group_directory_detail(org,g);raise exception 'applicant acquired staff access';exception when insufficient_privilege then null;end;
 begin perform public.tw_c3_group_intake_detail(org,g);raise exception 'applicant acquired settings access';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner,'session_id','10000000-0000-4000-8000-000000000001')::text,true);
 r:=public.tw_c3_group_intake_command(org,g,5,'update_eligibility','{"confirmScopeChange":true,"mode":"open_authenticated","applicantPrincipalIds":[]}');
 if r->>'eligibilityMode'<>'open_authenticated' or jsonb_array_length(r->'applicantPrincipalIds')<>0 then raise exception 'open mode failed';end if;
end $$;
reset role;
rollback;
