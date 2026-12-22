-- Exercise each actual CHECK definition in isolation without inserting files.
BEGIN;
DO $test$
DECLARE
  spec record;
  predicate text;
  sample text;
  accepted boolean;
BEGIN
  FOR spec IN SELECT * FROM (VALUES
    ('multipart_upload_sessions','provider_file_id'),
    ('approval_output_reservations','generation')
  ) AS checks(relation_name,field_name) LOOP
    SELECT pg_get_expr(conbin,conrelid) INTO STRICT predicate
    FROM pg_constraint
    WHERE conrelid=format('tw_identity.%I',spec.relation_name)::regclass
      AND conname=spec.relation_name||'_'||spec.field_name||'_check'
      AND contype='c' AND convalidated;
    FOREACH sample IN ARRAY ARRAY['a','X4._-',repeat('z',512),'',repeat('z',513),'a/b','a b'] LOOP
      EXECUTE format('SELECT (%s) FROM (SELECT $1::text AS %I) AS fixture',predicate,spec.field_name)
        INTO STRICT accepted USING sample;
      IF accepted IS DISTINCT FROM (sample IN ('a','X4._-',repeat('z',512))) THEN
        RAISE EXCEPTION 'Unexpected identifier policy for %',spec.relation_name;
      END IF;
    END LOOP;
  END LOOP;
END $test$;
ROLLBACK;
