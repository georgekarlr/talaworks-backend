-- Read-only release check. Run immediately before and after queue-session.sql
-- in the intended database. Returns metadata only, without any case records.
-- Apply only from ready_to_apply. After installation expect installed.
-- Any other result requires a review of the installed dashboard definition.
-- Compare the UTF-8 procedure body digest with the approved rehearsal pair.
-- The structural status alone cannot detect unrelated dashboard changes.
with dashboard as (
 select (select p.prosrc from pg_catalog.pg_proc p
         where p.oid=pg_catalog.to_regprocedure('tw_identity.group_dashboard_v1(jsonb)')) as body
), checks as (
 select body,
  cardinality(string_to_array(body,'perform tw_identity.require_data_processing();'))=2
   and strpos(body,'tw_identity.agenda_v1(')>0
   and strpos(body,'result jsonb')>0 as dependencies,
  cardinality(string_to_array(body,'return tw_identity.queue_page_v1(o,g,a,info,p_input);'))=2 as original_read,
  strpos(body,$guard$if cmd in ('queue','assign') and p_input ? 'expectedActor'
    and (a is null or p_input->'expectedActor' is distinct from to_jsonb(a)) then
  raise exception 'Session changed' using errcode='42501';$guard$)>0 as guarded,
  strpos(body,$read$result:=tw_identity.queue_page_v1(o,g,a,info,p_input);
  if p_input ? 'expectedActor' then
   result:=result||jsonb_build_object('self',a);
  end if;
  return result;$read$)>0 as scoped
 from dashboard
)
select case
 when body is null then 'missing_dashboard'
 when dependencies and original_read and strpos(body,'expectedActor')=0 then 'ready_to_apply'
 when dependencies and guarded and scoped and not original_read then 'installed'
 else 'review_required'
end as queue_session,
 encode(sha256(convert_to(body,'UTF8')),'hex') as dashboard_sha256
from checks;
