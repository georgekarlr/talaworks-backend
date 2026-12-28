-- Keep each policy's role, command, destination predicate and WITH CHECK.
-- Only the request-local setting is evaluated once per statement.
set local lock_timeout='650ms';
set local statement_timeout='6s';
do $guard$
begin
 if (select md5(string_agg(concat_ws('|',schemaname,tablename,policyname,roles,cmd,permissive,qual,with_check),E'\n' order by schemaname,tablename,policyname))
 from (select schemaname,tablename,policyname,roles,cmd,permissive,qual,with_check from pg_policies where schemaname like 'tw\_%' and concat(qual,with_check) ~ '(current_setting|auth\.)' order by 1,2,3) q) is distinct from 'f61de7939b3163211469c4a085c030ce'
 then raise exception 'Review changed storage policy definitions before applying'; end if;
end $guard$;
-- Reviewed while these relations are small. Avoid a blocking build on a grown table.
do $size$
begin
 if exists (select from pg_class c where c.relnamespace='tw_identity'::regnamespace
  and relname in ('group_grants','group_connections_v1','storage_attempts_v2') and pg_relation_size(c.oid)>4194304)
 then raise exception 'Use an online index build for larger tables'; end if;
end $size$;
create index group_grants_actor_org_idx on tw_identity.group_grants(principal_id,org_id,group_id) include(preset);
create index group_connections_source_idx on tw_identity.group_connections_v1(org_id,source_id);
create index group_connections_target_version_idx on tw_identity.group_connections_v1(org_id,target_id,target_version);
create index storage_attempts_submission_idx on tw_identity.storage_attempts_v2(submission_id);

alter policy http_owner_output_reservation_read on tw_identity.approval_output_reservations
 using (EXISTS ( SELECT 1
   FROM jsonb_array_elements((COALESCE(NULLIF((select current_setting('tw.runtime_destinations'::text, true)), ''::text), '[]'::text))::jsonb) m(value)
  WHERE ((m.value ->> 'destinationId'::text) = (approval_output_reservations.destination_id)::text)));
alter policy storage_v2_output_observation_lock on tw_identity.approval_output_reservations
 using (EXISTS ( SELECT 1
   FROM jsonb_array_elements((COALESCE(NULLIF((select current_setting('tw.runtime_destinations'::text, true)), ''::text), '[]'::text))::jsonb) m(value)
  WHERE ((m.value ->> 'destinationId'::text) = (approval_output_reservations.destination_id)::text)));
alter policy storage_v2_transfer_destination_read on tw_identity.attachment_destinations
 using (EXISTS ( SELECT 1
   FROM jsonb_array_elements((COALESCE(NULLIF((select current_setting('tw.runtime_destinations'::text, true)), ''::text), '[]'::text))::jsonb) m(value)
  WHERE ((m.value ->> 'destinationId'::text) = (attachment_destinations.id)::text)));
alter policy http_owner_reservations_read on tw_identity.attachment_reservations
 using (EXISTS ( SELECT 1
   FROM jsonb_array_elements((COALESCE(NULLIF((select current_setting('tw.runtime_destinations'::text, true)), ''::text), '[]'::text))::jsonb) m(value)
  WHERE ((m.value ->> 'destinationId'::text) = (attachment_reservations.destination_id)::text)));
alter policy storage_v2_applicant_observation_lock on tw_identity.attachment_reservations
 using (EXISTS ( SELECT 1
   FROM jsonb_array_elements((COALESCE(NULLIF((select current_setting('tw.runtime_destinations'::text, true)), ''::text), '[]'::text))::jsonb) m(value)
  WHERE ((m.value ->> 'destinationId'::text) = (attachment_reservations.destination_id)::text)));
alter policy storage_v2_legacy_multipart_read on tw_identity.multipart_upload_sessions
 using (EXISTS ( SELECT 1
   FROM jsonb_array_elements((COALESCE(NULLIF((select current_setting('tw.runtime_destinations'::text, true)), ''::text), '[]'::text))::jsonb) m(value)
  WHERE ((m.value ->> 'destinationId'::text) = (multipart_upload_sessions.destination_id)::text)));
alter policy http_owner_bound_principal_read on tw_identity.principals
 using ((id)::text = NULLIF((select current_setting('request.jwt.claim.sub'::text, true)), ''::text));
