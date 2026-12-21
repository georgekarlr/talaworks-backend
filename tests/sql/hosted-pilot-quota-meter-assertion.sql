-- Fixture-local independent meter assertion; include in the audit session.
CREATE FUNCTION pg_temp.assert_pilot_meter(p_org uuid,p_offset bigint DEFAULT 0)
RETURNS void LANGUAGE plpgsql AS $meter$
DECLARE tbl text; charge bigint; total bigint:=0; q tw_identity.organization_database_quota_v1%rowtype;
BEGIN
 FOREACH tbl IN ARRAY ARRAY['organizations','memberships','invitations','audit','groups','group_grants','group_intake_settings','group_applicants','intake_rule_versions','data_submissions','data_case_events','data_case_workflow'] LOOP
  EXECUTE format('SELECT coalesce(sum(octet_length(convert_to(to_jsonb(t)::text,''UTF8''))),0)::bigint FROM tw_identity.%I t WHERE tw_identity.database_quota_scope_v1(%L,to_jsonb(t))=$1',tbl,tbl) INTO charge USING p_org;
  total:=total+charge;
 END LOOP;
 SELECT * INTO STRICT q FROM tw_identity.organization_database_quota_v1 WHERE org_id=p_org;
 IF q.used_bytes IS DISTINCT FROM total+p_offset THEN RAISE EXCEPTION 'Usage mismatch: actual %, expected %',q.used_bytes,total+p_offset; END IF;
 IF q.reserved_bytes IS DISTINCT FROM (SELECT coalesce(sum(remaining_bytes),0)::bigint FROM tw_identity.database_case_completion_v1 WHERE org_id=p_org) THEN RAISE EXCEPTION 'Case reserve accounting mismatch'; END IF;
END $meter$;
