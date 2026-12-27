-- In a disposable test database with tw_identity.actor() bound to test.viewer.
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); data jsonb;
 cmd jsonb:='{"action":"save","revision":0,"personal":{"fullName":"Sample","birthDate":"1990-01-01","mobile":"+63 900 000 0000","email":"info@example.test","address":""},
 "businesses":[{"businessName":"Shop","businessAddress":"City","registration":"001","businessMobile":"","businessEmail":""}]}';
begin
 insert into tw_identity.principals values(a,'active'),(b,'active');
 perform set_config('test.viewer',a::text,true);
 assert public.tw_citizen_profile_v1('{"action":"read"}')->>'revision'='0';
 data:=public.tw_citizen_profile_v1(cmd);
 assert data->>'owner'=a::text and data#>>'{businesses,0,registration}'='001';
 begin perform public.tw_citizen_profile_v1(cmd);raise exception 'Stale overwrite';exception when serialization_failure then null;end;
 perform set_config('test.viewer',b::text,true);
 assert public.tw_citizen_profile_v1('{"action":"read"}')->>'personal' is null;
 begin perform public.tw_citizen_profile_v1(cmd||jsonb_build_object('owner',a));raise exception 'Actor override';exception when invalid_parameter_value then null;end;
 begin perform public.tw_citizen_profile_v1(jsonb_set(cmd,'{personal,birthDate}','"2020-02-31"'));raise exception 'Invalid date';exception when invalid_parameter_value then null;end;
 begin perform public.tw_citizen_profile_v1(jsonb_set(cmd,'{personal,extra}','"private"'));raise exception 'Unknown key';exception when invalid_parameter_value then null;end;
 assert not has_function_privilege('anon','public.tw_citizen_profile_v1(jsonb)','execute');
 assert not has_table_privilege('authenticated','tw_identity.citizen_profiles_v1','select');
 perform set_config('test.viewer',a::text,true);
 assert public.tw_citizen_profile_v1('{"action":"read"}')->>'revision'='1';
end$$;
