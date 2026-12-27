create function public.tw_notice_summary_v1(p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare token text:=current_setting('request.headers',true)::jsonb->>'x-tw-collection';
begin
 if token is null or length(token)<>64 or not exists(select from tw_collection.verifier where fingerprint=sha256(convert_to(token,'UTF8')))
 then raise insufficient_privilege;end if;
 -- Only aggregate counts leave this project. Exclude addresses, endpoints, leases, recipients and content.
 return (select coalesce(jsonb_agg(to_jsonb(t)),'[]') from (
  select channel,state,reminder is null as test,count(*) as count,sum(attempts-1) as retries,max(started) as latest
  from tw_terms_v2.notice_attempts where started>=now()-interval '24 hours' group by 1,2,3
 ) t);
end $$;
revoke all on function public.tw_notice_summary_v1(jsonb) from public,anon,authenticated,service_role;
grant execute on function public.tw_notice_summary_v1(jsonb) to anon;
