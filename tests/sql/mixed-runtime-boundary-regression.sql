begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where byos_enabled or file_lifecycle_enabled) then raise exception 'Unexpected activation';end if;
 if has_function_privilege('authenticated','tw_identity.attachment_bind_runtime(jsonb)','EXECUTE') or has_function_privilege('anon','tw_identity.runtime_destination_configured(uuid)','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.attachment_bind_runtime(jsonb)','EXECUTE') or not has_function_privilege('tw_attachment_service','tw_identity.attachment_bind_runtime(jsonb)','EXECUTE') then raise exception 'Manifest privilege boundary failed';end if;
 if tw_identity.attachment_bind_runtime('[]'::jsonb) then raise exception 'Fixture admin bypassed manifest';end if;
 if tw_identity.runtime_destination_configured('00000000-0000-4000-8000-000000000001') then raise exception 'Unknown destination accepted';end if;
end $$;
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

-- Synthetic registry rows in rollback fixture. Direct helper checks by fixture admin are
-- NOT a positive restricted-login/TLS integration test.
insert into tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes)
values ('60000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','byos','Customer fixture',10485760);
do $$begin
 begin update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000002';raise exception 'Unbound BYOS enabled';exception when insufficient_privilege then null;end;
 begin update tw_identity.attachment_destinations set mode='byos',enabled=false,verified_at=null where id='60000000-0000-4000-8000-000000000001';raise exception 'Managed destination reclassified';exception when insufficient_privilege then null;end;
end $$;
insert into tw_identity.byos_destination_bindings(destination_id,provider,fingerprint)
values ('60000000-0000-4000-8000-000000000002','b2_native_v4',repeat('a',64));
update tw_identity.attachment_destinations set enabled=true,verified_at=now() where id='60000000-0000-4000-8000-000000000002';
do $$
declare m uuid:='60000000-0000-4000-8000-000000000001'; b uuid:='60000000-0000-4000-8000-000000000002'; manifest jsonb;
begin
 manifest:=jsonb_build_array(jsonb_build_object('destinationId',m,'mode','talaworks_managed','fingerprint',null),jsonb_build_object('destinationId',b,'mode','byos','fingerprint',repeat('a',64)));
 perform set_config('tw.runtime_destinations',manifest::text,true);
 if not tw_identity.runtime_destination_configured(m) or tw_identity.runtime_destination_configured(b) then raise exception 'Disabled BYOS registry check failed';end if;
 update tw_identity.data_intake_gate set byos_enabled=true where singleton;
 if not tw_identity.runtime_destination_configured(b) then raise exception 'Matching synthetic binding rejected';end if;
 perform set_config('tw.runtime_destinations',jsonb_set(manifest,'{1,fingerprint}',to_jsonb(repeat('b',64)))::text,true);
 if tw_identity.runtime_destination_configured(b) then raise exception 'Wrong fingerprint accepted';end if;
 perform set_config('tw.runtime_destinations',jsonb_set(manifest,'{1,mode}','"talaworks_managed"'::jsonb)::text,true);
 if tw_identity.runtime_destination_configured(b) then raise exception 'Wrong mode accepted';end if;
 perform set_config('tw.runtime_destinations','[]',true);
 if tw_identity.runtime_destination_configured(m) or tw_identity.runtime_destination_configured(b) then raise exception 'Unconfigured destination accepted';end if;
 begin update tw_identity.byos_destination_bindings set fingerprint=repeat('c',64) where destination_id=b;raise exception 'Binding overwritten';exception when insufficient_privilege then null;end;
end $$;
rollback;
