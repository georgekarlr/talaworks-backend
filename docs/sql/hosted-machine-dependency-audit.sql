-- Read-only bounded candidate dependency scan. NOT semantic call graph,
-- privilege proof, migration or authorization to execute application code.
-- Root signatures are derived from the disposable HTTP fixture owner grants.
-- Shared roots are conservatively included for both purposes; rederive when
-- contracts change. All matching overloads included. Comments/strings may
-- overcount; unqualified/quoted/dynamic calls, triggers, operator/type and
-- RLS dependencies can be missed. No function bodies returned.
WITH RECURSIVE roots(purpose,sig) AS (VALUES
 ('transfer','auth.jwt()'),
 ('transfer','tw_identity.actor()'),
 ('transfer','tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)'),
 ('transfer','tw_identity.runtime_destination_configured(uuid)'),
 ('transfer','tw_identity.physical_binding_matches(uuid,text,text)'),
 ('transfer','tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'),
 ('transfer','tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer)'),
 ('transfer','tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)'),
 ('transfer','tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)'),
 ('transfer','tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'),
 ('transfer','tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)'),
 ('transfer','tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'),
 ('transfer','tw_identity.record_output_stored(uuid,uuid,uuid,text)'),
 ('transfer','tw_identity.require_staff_output_transfer()'),
 ('transfer','tw_identity.service_attachment_read_target(uuid,uuid)'),
 ('transfer','tw_identity.service_claim_attachment(uuid,uuid,integer)'),
 ('transfer','tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'),
 ('transfer','tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'),
 ('transfer','tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'),
 ('transfer','tw_identity.service_file_control(uuid,uuid,uuid[])'),
 ('transfer','tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'),
 ('transfer','tw_identity.service_file_form(uuid,uuid,uuid[])'),
 ('transfer','tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'),
 ('transfer','tw_identity.service_released_output_page(uuid,uuid,integer)'),
 ('transfer','tw_identity.service_released_output_target(uuid,uuid)'),
 ('transfer','tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'),
 ('transfer','tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'),
 ('transfer','tw_identity.service_staff_output_command(uuid,integer,jsonb)'),
 ('transfer','tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'),
 ('cleanup','auth.jwt()'),
 ('cleanup','tw_identity.actor()'),
 ('cleanup','tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)'),
 ('cleanup','tw_identity.runtime_destination_configured(uuid)'),
 ('cleanup','tw_identity.physical_binding_matches(uuid,text,text)'),
 ('cleanup','tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'),
 ('cleanup','tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'),
 ('cleanup','tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)'),
 ('cleanup','tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'),
 ('cleanup','tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'),
 ('cleanup','tw_identity.multipart_recovery_target(uuid,uuid,text,text)'),
 ('cleanup','tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'),
 ('cleanup','tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'),
 ('cleanup','tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)')
), root_ids AS (
 SELECT purpose,to_regprocedure(sig)::oid AS oid FROM roots WHERE to_regprocedure(sig) IS NOT NULL
), funcs AS MATERIALIZED (
 SELECT p.oid,p.proname,n.nspname,p.proowner,p.prosecdef,p.proconfig,p.prosrc
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname IN ('tw_identity','auth') AND p.prokind='f'
), edges AS MATERIALIZED (
 SELECT DISTINCT f.oid AS src,g.oid AS dst FROM funcs f
 CROSS JOIN LATERAL regexp_matches(f.prosrc,'(tw_identity|auth)\s*\.\s*([a-zA-Z_][a-zA-Z_0-9]*)\s*\(','gi') m
 JOIN funcs g ON g.nspname=lower(m[1]) AND g.proname=lower(m[2])
 UNION
 SELECT d.objid,d.refobjid FROM pg_depend d JOIN funcs f ON f.oid=d.objid JOIN funcs g ON g.oid=d.refobjid
 WHERE d.classid='pg_proc'::regclass AND d.refclassid='pg_proc'::regclass
), reachable(purpose,oid) AS (
 SELECT purpose,oid FROM root_ids
 UNION SELECT r.purpose,e.dst FROM reachable r JOIN edges e ON e.src=r.oid
), scope AS (
 SELECT r.purpose,f.* FROM funcs f JOIN reachable r USING(oid)
), shared AS (
 SELECT oid FROM reachable GROUP BY oid HAVING count(distinct purpose)=2
), combined AS (
 SELECT DISTINCT ON (oid) * FROM scope ORDER BY oid,purpose
)
SELECT purpose,count(*) AS reachable_candidates,
 count(*) FILTER (WHERE prosecdef) AS definer_candidates,
 count(*) FILTER (WHERE prosrc ~* '\msession_user\M') AS session_user_text_candidates,
 count(*) FILTER (WHERE oid IN (SELECT oid FROM shared)) AS overlap_candidates,
 (SELECT count(*) FROM root_ids r WHERE r.purpose=scope.purpose) AS present_roots
FROM scope GROUP BY purpose
UNION ALL
SELECT 'combined',count(*),count(*) FILTER (WHERE prosecdef),
 count(*) FILTER (WHERE prosrc ~* '\msession_user\M'),
 (SELECT count(*) FROM shared),(SELECT count(DISTINCT oid) FROM root_ids)
FROM combined ORDER BY purpose;
