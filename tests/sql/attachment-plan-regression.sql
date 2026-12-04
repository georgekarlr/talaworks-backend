\set ON_ERROR_STOP on
-- Run only in disposable database after C2, C3 directory/settings and D1 candidates.
begin;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'data'||i||'@example.invalid',now() from generate_series(1,3) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,3) i;
insert into tw_identity.principals(id) select id from auth.users;
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users;
insert into tw_identity.organizations(id,name,owner_id) values ('20000000-0000-4000-8000-000000000001','Data fixture','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',true);
insert into tw_identity.groups(id,org_id,name,owner_id,status) values ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Data group','00000000-0000-4000-8000-000000000001','paused');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','Owner');
insert into tw_identity.group_intake_settings(org_id,group_id,instructions,metadata_fields,eligibility_mode) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','Fixture instructions','[{"id":"40000000-0000-4000-8000-000000000001","label":"Amount","type":"number","required":true}]','allowlist');
insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003','Manager');
insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes,enabled,verified_at) values
 ('60000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','talaworks_managed','Primary',10485760,true,now());
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where ((n.nspname='public' and p.proname in ('tw_d2_attachment_plan','tw_d2_save_attachment_plan')) or (n.nspname='tw_identity' and p.proname in ('require_attachment_planning','attachment_plan_detail','attachment_plan_save','data_intake_control'))) and has_function_privilege('service_role',p.oid,'EXECUTE'))
   or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('attachment_destinations','group_attachment_plans') and has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
  then raise exception 'D2 planning service role boundary failed';end if;
 end if;
end $$;
do $$begin
 if has_table_privilege('authenticated','tw_identity.group_attachment_plans','SELECT,INSERT,UPDATE,DELETE') or has_function_privilege('anon','public.tw_d2_attachment_plan(uuid,uuid)','EXECUTE') then raise exception 'Plan privilege boundary failed';end if;
end $$;
update tw_identity.data_intake_gate set enabled=true,processing_enabled=true where singleton;
set local role authenticated;
do $$begin
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}',true);
 begin perform public.tw_d2_attachment_plan('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001');raise exception 'Planning gate bypass';exception when insufficient_privilege then null;end;
end $$;
reset role;
update tw_identity.data_intake_gate set attachment_planning_enabled=true where singleton;
set local role authenticated;
do $$
declare org uuid:='20000000-0000-4000-8000-000000000001'; grp uuid:='30000000-0000-4000-8000-000000000001'; r jsonb;
 owner_claim text:='{"sub":"00000000-0000-4000-8000-000000000001","session_id":"10000000-0000-4000-8000-000000000001"}';
 manager_claim text:='{"sub":"00000000-0000-4000-8000-000000000003","session_id":"10000000-0000-4000-8000-000000000003"}';
 plan jsonb:='{"confirm":true,"mode":"talaworks_managed","destinationId":"60000000-0000-4000-8000-000000000001","slots":[{"slotId":"70000000-0000-4000-8000-000000000001","label":"Supporting document","minFiles":1,"maxFiles":1,"maxBytes":1048576,"allowedMimeTypes":["application/pdf"]}]}';
begin
 perform set_config('request.jwt.claims',owner_claim,true);
 r:=public.tw_d2_attachment_plan(org,grp);
 if r->>'mode'<>'none' or (r->>'uploadsAvailable')::boolean then raise exception 'Unsafe default';end if;
 perform public.tw_d1_publish_rules(org,grp,1,'no_repeat');
 perform set_config('request.jwt.claims',manager_claim,true);
 r:=public.tw_d2_attachment_plan(org,grp);
 if (r->>'canEdit')::boolean then raise exception 'Manager edit enabled';end if;
 begin perform public.tw_d2_save_attachment_plan(org,grp,2,plan);raise exception 'Manager saved plan';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claims',owner_claim,true);
 begin perform public.tw_d2_save_attachment_plan(org,grp,1,plan);raise exception 'Stale plan saved';exception when serialization_failure then null;end;
 begin perform public.tw_d2_save_attachment_plan(org,grp,2,jsonb_set(plan,'{destinationId}','"60000000-0000-4000-8000-000000000002"'));raise exception 'Unknown destination selected';exception when insufficient_privilege then null;end;
 begin perform public.tw_d2_save_attachment_plan(org,grp,2,jsonb_set(plan,'{slots,0,maxFiles}','0'));raise exception 'Zero maximum accepted';exception when invalid_parameter_value then null;end;
 begin perform public.tw_d2_save_attachment_plan(org,grp,2,jsonb_set(plan,'{slots,0,maxBytes}','-1'));raise exception 'Negative size accepted';exception when invalid_parameter_value then null;end;
 plan:=jsonb_set(jsonb_set(jsonb_set(plan,'{slots,0,minFiles}','6'),'{slots,0,maxFiles}','null'),'{slots,0,maxBytes}','null');
 r:=public.tw_d2_save_attachment_plan(org,grp,2,plan);
 if r->'slots'->0->'maxFiles' is distinct from 'null'::jsonb or r->'slots'->0->'maxBytes' is distinct from 'null'::jsonb or (r->'slots'->0->>'minFiles')::bigint<>6 then raise exception 'Unlimited plan round trip failed';end if;
 if (r->>'revision')::integer<>3 or r->>'mode'<>'talaworks_managed' or (r->>'uploadsAvailable')::boolean then raise exception 'File plan failed';end if;
 if (public.tw_d1_intake_control(org,grp)->>'canOpen')::boolean then raise exception 'File plan bypass';end if;
 begin perform public.tw_d1_set_intake(org,grp,3,'open',true);raise exception 'File plan opened data-only intake';exception when insufficient_privilege then null;end;
 r:=public.tw_d2_save_attachment_plan(org,grp,3,'{"confirm":true,"mode":"none","destinationId":null,"slots":[]}');
 if r->>'mode'<>'none' or jsonb_array_length(r->'slots')<>0 then raise exception 'Plan clear failed';end if;
 r:=public.tw_d1_set_intake(org,grp,4,'open',true);
 if r->>'status'<>'active' then raise exception 'Data-only opening failed';end if;
 begin perform public.tw_d2_save_attachment_plan(org,grp,5,plan);raise exception 'Active intake plan changed';exception when insufficient_privilege then null;end;
end $$;
reset role;
rollback;
