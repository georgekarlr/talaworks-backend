-- Run against the workspace migration in a disposable fixture with synthetic notices.
do $test$
declare
 citizen jsonb:='{"audience":{"role":"applicant"},"action":"list","mailPrefs":true}';
 city jsonb:='{"audience":{"role":"staff","organizationId":"00000000-0000-4000-8000-000000000001"},"action":"list","mailPrefs":true}';
 county jsonb:='{"audience":{"role":"staff","organizationId":"00000000-0000-4000-8000-000000000002"},"action":"list","mailPrefs":true}';
 x jsonb; y jsonb; z jsonb;
begin
 x:=public.tw_action_center_v1(citizen);
 y:=public.tw_action_center_v1(city);
 z:=public.tw_action_center_v1(county);
 assert (x->>'unread')::int=2 and (y->>'unread')::int=23 and (z->>'unread')::int=1;
 assert jsonb_array_length(y->'items')=20;
 assert (public.tw_action_center_v1(city||'{"page":1}')#>>'{items,0,audience}')='staff';
 assert jsonb_array_length(public.tw_action_center_v1(city||'{"page":1}')->'items')=3;
 assert (public.tw_action_center_v1(city||'{"action":"count"}')->>'unread')::int=23;
 assert (public.tw_action_center_v1('{"action":"count"}')->>'unread')::int=26;
 begin
  perform public.tw_action_center_v1(city||jsonb_build_object('action','read','id',x#>>'{items,0,id}'));
  raise exception 'cross-workspace read succeeded';
 exception when serialization_failure then null; end;
 begin
  perform public.tw_action_center_v1(city||jsonb_build_object('action','read_all','stamp',z->>'stamp'));
  raise exception 'wrong confirmation accepted';
 exception when serialization_failure then null; end;
 begin
  perform public.tw_action_center_v1(jsonb_set(city,'{audience,organizationId}','"00000000-0000-4000-8000-000000000003"'));
  raise exception 'non-member accepted';
 exception when insufficient_privilege then null; end;
 begin
  perform public.tw_action_center_v1('{"action":"count","audience":{"role":"staff"}}');
  raise exception 'missing organization accepted';
 exception when invalid_parameter_value then null; end;
 y:=public.tw_action_center_v1(city||jsonb_build_object('action','read_all','stamp',y->>'stamp'));
 assert (y->>'unread')::int=0 and (y->>'pending')::int=1;
 assert (public.tw_action_center_v1(county)->>'unread')::int=1;
 assert (public.tw_action_center_v1(citizen)->>'unread')::int=2;
 x:=public.tw_action_center_v1(citizen||jsonb_build_object('action','read','id',x#>>'{items,0,id}'));
 assert (x->>'unread')::int=1;
 x:=public.tw_action_center_v1(citizen||'{"action":"settings","muted":[],"email":["applicant.messages"]}');
 y:=public.tw_action_center_v1(city||'{"action":"settings","muted":["messages"],"email":["staff.assignments"]}');
 assert (y->>'all')::int=1 and y->'muted'='["messages"]' and y->'email'='["staff.assignments"]';
 assert public.tw_action_center_v1(county)->'muted'='[]' and (public.tw_action_center_v1(county)->>'unread')::int=1;
 assert public.tw_action_center_v1(citizen)->'email'='["applicant.messages"]';
 assert public.tw_action_center_v1(citizen)->'muted'='[]';
end $test$;
