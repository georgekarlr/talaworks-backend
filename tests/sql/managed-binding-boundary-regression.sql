begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where managed_cleanup_worker_enabled or byos_cleanup_worker_enabled) then raise exception 'Unexpected activation';end if;
 if has_table_privilege('authenticated','tw_identity.managed_destination_bindings','SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('tw_attachment_cleanup','tw_identity.managed_destination_bindings','SELECT,INSERT,UPDATE,DELETE') or has_function_privilege('tw_attachment_cleanup','tw_identity.bound_byos_cleanup_target(uuid,uuid,text)','EXECUTE') or has_function_privilege('tw_attachment_service','tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)','EXECUTE') or not has_function_privilege('tw_attachment_cleanup','tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)','EXECUTE') then raise exception 'Unified binding privilege boundary failed';end if;
 if tw_identity.physical_binding_matches('10000000-0000-4000-8000-000000000001','talaworks_managed',repeat('a',64)) then raise exception 'Unknown managed destination accepted';end if;
end $$;
insert into auth.users(id,email,email_confirmed_at)
select ('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'data'||i||'@example.invalid',now() from generate_series(1,3) i;
insert into auth.sessions(id,user_id)
select ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,('00000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,3) i;
insert into tw_identity.principals(id) select id from auth.users where email like 'data%@example.invalid';
insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
select id,'talaworks://auth',id::text,'native_tala',email_confirmed_at from auth.users where email like 'data%@example.invalid';
insert into tw_identity.organizations(id,name,owner_id) values ('20000000-0000-4000-8000-000000000001','Data fixture','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id,can_create_groups) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',true);
insert into tw_identity.groups(id,org_id,name,owner_id,status) values ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Data group','00000000-0000-4000-8000-000000000001','paused');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','Owner');
insert into tw_identity.group_intake_settings(org_id,group_id,instructions,metadata_fields,eligibility_mode) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','Fixture instructions','[{"id":"40000000-0000-4000-8000-000000000001","label":"Amount","type":"number","required":true}]','allowlist');
insert into tw_identity.group_applicants(org_id,group_id,principal_id,added_by) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001');
insert into tw_identity.memberships(org_id,principal_id) values ('20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003');
insert into tw_identity.group_grants(org_id,group_id,principal_id,preset) values ('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003','Manager');

insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes) values
 ('60000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','talaworks_managed','Managed fixture',10485760);
do $$begin
 begin update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000001';raise exception 'Unbound managed enabled';exception when insufficient_privilege then null;end;
end $$;
insert into tw_identity.managed_destination_bindings(destination_id,provider,fingerprint) values ('60000000-0000-4000-8000-000000000001','b2_native_v4',repeat('a',64));
update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000001';

do $$declare d uuid:='60000000-0000-4000-8000-000000000001';begin
 if not tw_identity.physical_binding_matches(d,'talaworks_managed',repeat('a',64)) or tw_identity.physical_binding_matches(d,'byos',repeat('a',64)) or tw_identity.physical_binding_matches(d,'talaworks_managed',repeat('b',64)) then raise exception 'Physical scope mismatch';end if;
 perform set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId',d,'mode','talaworks_managed','fingerprint',null))::text,true);
 if tw_identity.runtime_destination_configured(d) then raise exception 'Legacy null binding accepted';end if;
 perform set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId',d,'mode','talaworks_managed','fingerprint',repeat('a',64)))::text,true);
 if not tw_identity.runtime_destination_configured(d) or tw_identity.destination_accepts_new_files(d) then raise exception 'Managed gate mismatch';end if;
 update tw_identity.data_intake_gate set attachment_cleanup_enabled=true,file_lifecycle_enabled=true,managed_cleanup_worker_enabled=true where singleton;
 if not tw_identity.destination_accepts_new_files(d) then raise exception 'Synthetic managed readiness mismatch';end if;
 begin update tw_identity.managed_destination_bindings set fingerprint=repeat('b',64) where destination_id=d;raise exception 'Binding overwritten';exception when insufficient_privilege then null;end;
end $$;
rollback;
