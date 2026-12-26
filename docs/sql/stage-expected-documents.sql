-- After stage-output-limits.sql. A signed-off description belongs to the
-- published form. It never grants access or creates an attachment.
do $documents$
declare
 source text:=pg_get_functiondef('tw_identity.validate_outcome_v1(uuid,uuid,jsonb,boolean)'::regprocedure);
 keys text:=$old$'delivery','maxFiles','maxBytes']$old$;
 marker text:=$old$if p ?| array['maxFiles','maxBytes'] then$old$;
begin
 if cardinality(string_to_array(source,keys))<>2 or cardinality(string_to_array(source,marker))<>2 then
  raise exception 'Check stage output limit migration';
 end if;
 source:=replace(source,keys,$new$'delivery','maxFiles','maxBytes','expectedDocuments']$new$);
 execute replace(source,marker,$new$if p ? 'expectedDocuments' and
  (jsonb_typeof(p->'expectedDocuments')<>'string' or length(p->>'expectedDocuments')>500
   or (p->>'expectedDocuments') !~ '[^[:space:]]') then
  raise exception 'Invalid expected documents' using errcode='22023';
 end if;
 if p ?| array['maxFiles','maxBytes','expectedDocuments'] then$new$);
end $documents$;
