-- Read-only installation check. Run once per database. Never invoke a business
-- function, inspect an application row or infer an approved identity from SQL.
WITH targets AS (
  SELECT to_regnamespace('tw_identity') IS NOT NULL OR
         to_regnamespace('talabridge_native') IS NOT NULL AS native,
         to_regnamespace('talabridge') IS NOT NULL AS registry
), installation AS (
  SELECT CASE WHEN native AND registry THEN 'mixed'
              WHEN native THEN 'native' WHEN registry THEN 'registry'
              ELSE 'unconfigured' END AS profile
  FROM targets
), required_functions(signature, result_type) AS (
  VALUES
    ('tw_identity.actor()', 'uuid'),
    ('tw_identity.group_dashboard_v1(jsonb)', 'jsonb'),
    ('tw_identity.data_my_submission(uuid)', 'jsonb'),
    ('tw_identity.data_my_history(uuid)', 'jsonb'),
    ('tw_identity.data_staff_detail(uuid,uuid,uuid)', 'jsonb'),
    ('tw_identity.flow_command_v1(jsonb)', 'jsonb'),
    ('tw_identity.case_activity_v1(jsonb)', 'jsonb'),
    ('tw_identity.data_draft_command(uuid,integer,text,jsonb)', 'jsonb'),
    ('tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text)', 'jsonb'),
    ('tw_identity.staff_output_status(uuid)', 'jsonb'),
    ('tw_identity.staff_output_page(uuid,integer,integer,uuid,integer)', 'jsonb'),
    ('tw_identity.service_output_command(uuid,jsonb)', 'jsonb'),
    ('tw_identity.released_output_page(uuid,uuid,integer)', 'jsonb'),
    ('public.tw_d2_acknowledge_output(uuid,uuid,uuid,boolean)', 'jsonb')
), required_tables(profile, relation, columns) AS (
  VALUES
    ('native','tw_identity.groups','{"org_id":"uuid","id":"uuid","status":"text"}'),
    ('native','talabridge_native.confirmations','{"operation":"uuid","fingerprint":"text","application":"uuid","receipt":"uuid","revision":"bigint","committed_at":"timestamp with time zone"}'),
    ('registry','talabridge.clients','{"id":"uuid","registration":"jsonb","revoked":"boolean"}'),
    ('registry','talabridge.oidc_flows','{"state_digest":"text","binding_digest":"text","profile":"text","client":"uuid","nonce":"text","verifier":"text","principal":"uuid","expires_at":"bigint"}'),
    ('registry','talabridge.links','{"id":"uuid","issuer":"text","tenant":"text","subject":"text","principal":"uuid","linked_at":"bigint","revoked":"boolean"}'),
    ('registry','talabridge.grants','{"id":"uuid","client":"uuid","identity_id":"uuid","permissions":"text[]","expires_at":"bigint","revoked":"boolean"}'),
    ('registry','talabridge.proofs','{"digest":"text","expires_at":"bigint"}'),
    ('registry','talabridge.sessions','{"digest":"text","grant_id":"uuid","expires_at":"bigint"}'),
    ('registry','talabridge.commands','{"client":"uuid","principal":"uuid","intent":"uuid","fingerprint":"text","application":"uuid","action":"text","started_at":"bigint","completed_at":"bigint","receipt":"uuid","operation":"uuid","native_atomic":"boolean","grant_id":"uuid"}'),
    ('registry','talabridge.events','{"id":"uuid","sequence":"bigint","grant_id":"uuid","application":"uuid","action":"text","revision":"bigint","created_at":"bigint","attempts":"integer","next_at":"bigint","status":"text"}'),
    ('registry','talabridge.enrollments','{"id":"uuid","client":"uuid","identity_id":"uuid","requested_at":"bigint","grant_id":"uuid"}'),
    ('registry','talabridge.identity_log','{"id":"bigint","identity_id":"uuid","actor":"uuid","client":"uuid","action":"text","occurred_at":"bigint"}'),
    ('registry','talabridge.management_log','{"id":"bigint","client":"uuid","actor":"uuid","occurred_at":"bigint","action":"text","grant_id":"uuid","permissions":"text[]","expires_at":"bigint"}')
), installed_tables AS (
  SELECT t.relation, c.oid,
    (SELECT jsonb_object_agg(a.attname, format_type(a.atttypid,a.atttypmod))
     FROM pg_attribute a WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped)
       @> t.columns::jsonb AS matches
  FROM required_tables t JOIN installation USING (profile)
  LEFT JOIN pg_class c ON c.oid=to_regclass(t.relation) AND c.relkind IN ('r','p')
), unique_keys(relation, fields, active_only) AS (
  VALUES
    ('talabridge_native.confirmations', 'operation', false),
    ('talabridge.clients', 'id', false),
    ('talabridge.oidc_flows', 'state_digest', false),
    ('talabridge.links', 'id', false),
    ('talabridge.links', 'issuer,tenant,subject', true),
    ('talabridge.grants', 'id', false),
    ('talabridge.grants', 'client,identity_id', true),
    ('talabridge.proofs', 'digest', false),
    ('talabridge.sessions', 'digest', false),
    ('talabridge.commands', 'client,principal,intent', false),
    ('talabridge.commands', 'operation', false),
    ('talabridge.events', 'id', false),
    ('talabridge.events', 'sequence', false),
    ('talabridge.enrollments', 'id', false),
    ('talabridge.enrollments', 'client,identity_id', false),
    ('talabridge.enrollments', 'grant_id', false),
    ('talabridge.identity_log', 'id', false),
    ('talabridge.management_log', 'id', false)
), private_schemas AS (
  SELECT oid, nspacl FROM pg_namespace
  WHERE nspname IN ('talabridge','talabridge_native')
), private_tables AS (
  SELECT c.oid, c.relacl FROM pg_class c JOIN private_schemas n ON n.oid=c.relnamespace
  WHERE c.relkind IN ('r','p','v','m','f')
), web_roles AS (
  SELECT oid FROM pg_roles WHERE rolname IN ('anon','authenticated')
), failures(reason) AS (
  SELECT 'Separate the native and registry databases' FROM installation WHERE profile='mixed'
  UNION ALL SELECT 'No installation found' FROM installation WHERE profile='unconfigured'
  UNION ALL
  SELECT 'Missing or incompatible function ' || signature
  FROM required_functions f CROSS JOIN installation
  WHERE profile='native' AND NOT EXISTS (
    SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure(f.signature)
    AND p.prokind='f' AND NOT p.proretset AND p.prorettype=to_regtype(f.result_type))
  UNION ALL
  SELECT 'Missing or incompatible table ' || relation FROM installed_tables WHERE matches IS NOT TRUE
  UNION ALL
  SELECT 'Missing or incompatible unique key on ' || relation || ' (' || fields || ')'
  FROM installed_tables t JOIN unique_keys k USING (relation)
  WHERE matches AND NOT EXISTS (
    SELECT 1 FROM pg_index i
    WHERE i.indrelid=t.oid AND i.indisunique AND i.indisvalid AND i.indisready
      AND i.indexprs IS NULL AND i.indimmediate
      AND CASE WHEN k.active_only THEN pg_get_expr(i.indpred,i.indrelid)='(NOT revoked)'
               ELSE i.indpred IS NULL END
      AND k.fields=(SELECT string_agg(a.attname,',' ORDER BY col.pos)
        FROM unnest(i.indkey) WITH ORDINALITY col(num,pos)
        JOIN pg_attribute a ON a.attrelid=t.oid AND a.attnum=col.num
        WHERE col.pos<=i.indnkeyatts
        HAVING bool_and(a.attnotnull) OR (k.relation='talabridge.enrollments' AND k.fields='grant_id')))
  UNION ALL
  SELECT 'Public or web access to the private schema' FROM private_schemas n
  WHERE EXISTS (SELECT 1 FROM aclexplode(n.nspacl) WHERE grantee=0)
     OR EXISTS (SELECT 1 FROM web_roles r WHERE has_schema_privilege(r.oid,n.oid,'USAGE,CREATE'))
  UNION ALL
  SELECT DISTINCT 'Public or web grant on a private relation' FROM private_tables t
  WHERE (
    EXISTS (SELECT 1 FROM aclexplode(t.relacl) WHERE grantee=0)
    OR EXISTS (SELECT 1 FROM pg_attribute a, LATERAL aclexplode(a.attacl)
               WHERE a.attrelid=t.oid AND grantee=0)
    OR EXISTS (SELECT 1 FROM web_roles r WHERE
      has_table_privilege(r.oid,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      OR has_any_column_privilege(r.oid,t.oid,'SELECT,INSERT,UPDATE,REFERENCES')))
)
SELECT profile, ARRAY(SELECT reason FROM failures ORDER BY reason) AS blockers FROM installation;
