-- After stage-activity.sql and stage-files.sql. Keep the immutable output
-- destination and slot identifier. Only the two maxima vary by stage.
do $limits$
declare
 validator text:=pg_get_functiondef('tw_identity.validate_outcome_v1(uuid,uuid,jsonb,boolean)'::regprocedure);
 projection text:=pg_get_functiondef('tw_identity.stage_outputs_v1(tw_identity.data_submissions)'::regprocedure);
 keys text:=$old$'checkpoint','message','delivery']$old$;
 before_live text:='if not live then return;end if;';
 delivery_read text:=$old$delivery:=tw_identity.outcome_for_v1(s)->>'delivery';$old$;
 before_slot text:=$old$v.slots:=jsonb_set(v.slots,'{0,minFiles}',case when delivery='required_files' then '1'::jsonb else '0'::jsonb end);$old$;
begin
 if cardinality(string_to_array(validator,keys))<>2 or cardinality(string_to_array(validator,before_live))<>2
    or cardinality(string_to_array(projection,delivery_read))<>2 or cardinality(string_to_array(projection,before_slot))<>2 then
  raise exception 'Check stage output migration prerequisites';
 end if;
 validator:=replace(validator,keys,$new$'checkpoint','message','delivery','maxFiles','maxBytes']$new$);
 execute replace(validator,before_live,$new$if p ?| array['maxFiles','maxBytes'] then
  if coalesce(p->>'delivery','') not in ('optional_files','required_files') then
   raise exception 'File limits require document delivery' using errcode='22023';
  end if;
  if p ? 'maxFiles' and (jsonb_typeof(p->'maxFiles')<>'number' or (p->>'maxFiles') !~ '^[1-9][0-9]{0,15}$'
     or (p->>'maxFiles')::numeric>9007199254740991) then
   raise exception 'Invalid maximum file count' using errcode='22023';
  end if;
  if p ? 'maxBytes' and (jsonb_typeof(p->'maxBytes')<>'number' or (p->>'maxBytes') !~ '^[1-9][0-9]{0,7}$'
     or (p->>'maxBytes')::numeric>10000000) then
   raise exception 'Invalid maximum file size' using errcode='22023';
  end if;
 end if;
 if not live then return;end if;$new$);
 -- The original projection resolves the submitted form and version. Older
 -- outcomes omit both fields and retain the stored slot's original limits.
 projection:=replace(projection,'delivery text;','delivery text; outcome jsonb;');
 projection:=replace(projection,delivery_read,$new$outcome:=tw_identity.outcome_for_v1(s);
  delivery:=outcome->>'delivery';$new$);
 execute replace(projection,before_slot,$new$v.slots:=jsonb_set(v.slots,'{0}',(v.slots->0)
   ||jsonb_build_object('minFiles',case when delivery='required_files' then 1 else 0 end)
   ||jsonb_strip_nulls(jsonb_build_object(
      'maxFiles',outcome->'maxFiles',
      'maxBytes',outcome->'maxBytes')));$new$);
end $limits$;
