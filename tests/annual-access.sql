BEGIN;
DO $test$
DECLARE o record;
BEGIN
 FOR o IN SELECT id,owner_id FROM tw_identity.organizations WHERE status='active' AND NOT EXISTS(SELECT 1 FROM tw_billing_private.annual_term_v1(id)) LOOP
  IF tw_identity.org_projection(o.id,o.owner_id)#>>'{subscription,access}' NOT IN ('unsubscribed','expired') THEN RAISE EXCEPTION 'Missing owner state';END IF;
  BEGIN
   PERFORM tw_billing_private.assert_new_workspace_v1(o.owner_id);
   RAISE EXCEPTION 'Duplicate unpaid organization accepted';
  EXCEPTION WHEN unique_violation THEN NULL; END;
  BEGIN
   PERFORM tw_identity.group_directory_lock(o.id,o.owner_id);
   RAISE EXCEPTION 'Unpaid workspace available';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
END
$test$;
ROLLBACK;
