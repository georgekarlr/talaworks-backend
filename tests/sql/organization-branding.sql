-- Run after the disposable service-directory fixture, quota functions and branding migration.
do $$
declare
 o uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid();
 org jsonb:=jsonb_build_object('organizationId',o);
 link jsonb:=org||jsonb_build_object('groupId',g,'action','appearance');
 brand jsonb:='{"color":"#0e7490","header":"banner","layout":"list","receipt":"reference","intro":"Bring ID","note":"Thank you","tagline":"Community services"}';
 edit jsonb:=org||jsonb_build_object('action','brand','branding',brand,'revision',0);
 result jsonb;charged bigint;
begin
 perform set_config('test.viewer',o::text,true);
 insert into tw_identity.organizations values(o,'Test City','active');
 insert into tw_identity.organization_database_quota_v1(org_id) values(o);
 insert into tw_identity.groups values(g,o,'Business Permit','active');
 insert into tw_identity.group_intake_settings values(o,g,'allowlist');
 insert into tw_identity.intake_rule_versions values(o,g,1);
 insert into tw_identity.data_intake_gate values(true);
 assert public.tw_directory_v1(org||'{"action":"manage"}')->>'branding' is null;
 result:=public.tw_directory_v1(edit);
 assert result->'branding'=brand and result->>'published'='false';
 select used_bytes into charged from tw_identity.organization_database_quota_v1 where org_id=o;
 assert charged>0;
 assert public.tw_directory_public_v1(org)->>'profile' is null;
 begin perform public.tw_directory_v1(edit);raise exception 'Stale overwrite';exception when serialization_failure then null;end;
 begin perform public.tw_directory_v1(jsonb_set(edit||'{"revision":1}','{branding,color}','"red; display:none"'));raise exception 'Invalid CSS';exception when check_violation then null;end;
 perform set_config('test.viewer',a::text,true);
 begin perform public.tw_directory_v1(edit);raise exception 'Non-owner';exception when insufficient_privilege then null;end;
 assert public.tw_directory_v1(link)->>'appearance' is null;
 insert into tw_identity.group_applicants values(o,g,a);
 assert public.tw_directory_v1(link)#>>'{appearance,branding,intro}'='Bring ID';
 delete from tw_identity.group_applicants;
 insert into tw_identity.data_submissions values(sid,o,g,a,'submitted');
 assert public.tw_directory_v1(link||jsonb_build_object('submissionId',sid))#>>'{appearance,branding,note}'='Thank you';
 assert public.tw_directory_v1(link||jsonb_build_object('submissionId',gen_random_uuid()))->>'appearance' is null;
 perform set_config('test.viewer',o::text,true);
 assert public.tw_directory_v1(link||jsonb_build_object('submissionId',sid))->>'appearance' is null;
 insert into tw_identity.group_grants values(o,g,o);
 assert public.tw_directory_v1(link||jsonb_build_object('submissionId',sid))#>>'{appearance,branding,note}'='Thank you';
 perform public.tw_directory_v1(org||'{"action":"profile","published":true,"description":"About","logo":"","revision":1}');
 perform public.tw_directory_v1(link||'{"action":"service","revision":2,"visibility":"public","category":"Permits","summary":"Test","requirements":"","estimate":"","eligibility":""}');
 result:=public.tw_directory_public_v1(org);
 assert result#>>'{profile,branding,color}'='#0e7490' and result#>>'{items,0,branding,layout}'='list';
 assert result::text not like '%Bring ID%' and result::text not like '%Thank you%';
 result:=public.tw_directory_v1(edit||'{"revision":3,"branding":null}');
 assert result->>'branding' is null and result->>'published'='true' and result#>>'{groups,0,visibility}'='public';
 assert (select used_bytes from tw_identity.organization_database_quota_v1 where org_id=o)<charged;
end$$;
