-- Closed catalog regression for a dedicated local disposable PostgreSQL database.
-- Apply the reviewed hosted candidate chain in the clone first. No gate, ACL,
-- trigger, quota, fixture, provider or application data is changed by this test.
-- Not part of the older fixture runner; never point that runner at hosted data.
BEGIN READ ONLY;
SET LOCAL statement_timeout='30s';
SET LOCAL lock_timeout='2s';
DO $closed$
DECLARE item record;role_name text;fn text;rel oid;proc oid;guard_name text;required_trigger record;
 roles text[]:=ARRAY['anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner','tw_attachment_service','tw_attachment_cleanup','tw_storage_v2_registry_owner'];
BEGIN
 IF current_database()<>'tw_d3_recovery_review' OR inet_server_addr() IS NOT NULL
 OR current_user<>'postgres' OR session_user<>'postgres'
 THEN RAISE EXCEPTION 'Dedicated local disposable review database required';END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 THEN RAISE EXCEPTION 'Closed review gates required';END IF;
 FOREACH guard_name IN ARRAY ARRAY['workflow_attachment_recovery_review_only_v1','workflow_attachment_removal_review_only_v1','workflow_attachment_retirement_review_only_v1'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_constraint c WHERE c.conrelid='tw_identity.data_intake_gate'::regclass AND c.conname=guard_name AND c.contype='c' AND c.convalidated)
  THEN RAISE EXCEPTION 'Missing validated review constraint: %',guard_name;END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint c WHERE c.conrelid='tw_identity.organization_database_quota_v1'::regclass AND c.conname='quota_full_lifecycle_pending_v1' AND c.convalidated)
 THEN RAISE EXCEPTION 'Quota review constraint missing';END IF;
 FOREACH role_name IN ARRAY roles LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN RAISE EXCEPTION 'Missing expected role: %',role_name;END IF;
 END LOOP;
 FOR item IN SELECT * FROM (VALUES
  ('workflow_recovery_jobs_v1','recovery'),('workflow_recovery_opens_v1','recovery'),('workflow_recovery_evidence_v1','recovery'),
  ('workflow_removal_approvals_v1','removal'),('workflow_removal_spends_v1','removal'),('workflow_removal_terminals_v1','removal'),
  ('workflow_recovery_renewals_v1','renewal'),('workflow_recovery_rechecks_v1','evidence'),('workflow_recovery_recheck_opens_v1','evidence'),
  ('workflow_removal_evidence_v1','evidence'),('workflow_attachment_retirements_v1','retirement'),('workflow_unspent_retirements_v1','unspent')
 ) AS v(table_name,prefix) LOOP
  rel:=to_regclass('tw_identity.'||item.table_name);
  IF rel IS NULL OR NOT EXISTS(SELECT 1 FROM pg_class c WHERE c.oid=rel AND c.relkind='r' AND c.relrowsecurity)
  THEN RAISE EXCEPTION 'Missing protected ledger: %',item.table_name;END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid=rel AND contype='p' AND convalidated)
  OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid=rel AND contype='f' AND convalidated)
  THEN RAISE EXCEPTION 'Ledger primary/foreign key missing: %',item.table_name;END IF;
  IF EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a WHERE c.oid=rel AND a.grantee=0)
  THEN RAISE EXCEPTION 'Public ledger privilege: %',item.table_name;END IF;
  FOREACH role_name IN ARRAY roles LOOP
   IF has_table_privilege(role_name,rel,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
   OR has_any_column_privilege(role_name,rel,'SELECT,INSERT,UPDATE,REFERENCES')
   THEN RAISE EXCEPTION 'Unexpected ledger privilege: % / %',item.table_name,role_name;END IF;
  END LOOP;
  FOR required_trigger IN SELECT * FROM (VALUES
   (item.prefix||'_immutable_v1','storage_deny_history_change_v2',27),
   (item.prefix||'_no_truncate_v1','storage_deny_history_change_v2',34),
   (item.prefix||'_review_only_v1','deny_workflow_dispatch_record_v1',7),
   ('zz_database_quota_v1','account_database_quota_v1',29),
   ('zz_database_quota_no_truncate_v1','deny_unmetered_database_truncate_v1',34)
  ) AS t(trigger_name,function_name,trigger_type) LOOP
   IF NOT EXISTS(SELECT 1 FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE t.tgrelid=rel AND t.tgname=required_trigger.trigger_name AND NOT t.tgisinternal AND t.tgenabled IN ('O','A')
    AND t.tgtype=required_trigger.trigger_type AND n.nspname='tw_identity' AND p.proname=required_trigger.function_name)
   THEN RAISE EXCEPTION 'Missing active ledger guard: % / %',item.table_name,required_trigger.trigger_name;END IF;
  END LOOP;
 END LOOP;
 FOREACH fn IN ARRAY ARRAY[
  'workflow_recovery_scope_v1(uuid,uuid,uuid)','workflow_recovery_jobs_page_v1(jsonb)','workflow_recovery_candidates_v1(jsonb)',
  'workflow_recovery_approve_v1(jsonb)','workflow_recovery_open_v1(jsonb)','workflow_recovery_observe_v1(jsonb)',
  'workflow_recovery_renew_v1(text,jsonb)','workflow_recovery_recheck_approve_v1(jsonb)','workflow_recovery_recheck_open_v1(jsonb)','workflow_recovery_recheck_observe_v1(jsonb)',
  'workflow_removal_approve_v1(uuid,boolean)','workflow_removal_target_v1(uuid)','workflow_removal_spend_v1(uuid,uuid,text)',
  'workflow_removal_record_evidence_v1(uuid,uuid,text,text,text)','workflow_removal_terminal_v1(uuid,uuid,text,text,text)','workflow_removal_settle_evidence_v1(jsonb)',
  'workflow_retire_closed_reservation_v1(jsonb)','workflow_retire_unspent_v1(jsonb)'
 ] LOOP
  proc:=to_regprocedure('tw_identity.'||fn);
  IF proc IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=proc AND p.prosecdef)
  THEN RAISE EXCEPTION 'Missing private function: %',fn;END IF;
  IF EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=proc AND a.grantee=0)
  THEN RAISE EXCEPTION 'Public function privilege: %',fn;END IF;
  FOREACH role_name IN ARRAY roles LOOP
   IF has_function_privilege(role_name,proc,'EXECUTE') THEN RAISE EXCEPTION 'Unexpected direct function privilege: % / %',fn,role_name;END IF;
  END LOOP;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE t.tgrelid='tw_identity.workflow_removal_terminals_v1'::regclass AND t.tgname='zz_workflow_removal_settle_v1'
  AND t.tgtype=5 AND NOT t.tgisinternal AND t.tgenabled IN ('O','A') AND n.nspname='tw_identity' AND p.proname='workflow_removal_settle_v1')
 THEN RAISE EXCEPTION 'Terminal settlement trigger missing';END IF;
END $closed$;
ROLLBACK;
