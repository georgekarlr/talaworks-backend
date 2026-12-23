CREATE OR REPLACE FUNCTION tw_billing_private.subscription_summary_v1(p_org uuid,p_actor uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $summary$
 SELECT jsonb_build_object('access',tw_billing_private.access_v1(o.id,p_actor)) ||
 CASE WHEN p_actor=o.owner_id THEN jsonb_build_object(
  'staffSeats',coalesce(t.staff_seats,0),'expiresAt',t.ends_at,
  'fileBytes',coalesce(t.file_bytes,0),'databaseBytes',coalesce(t.database_bytes,0),
  'revision',coalesce(s.revision,0),'priority',coalesce(s.priority,'{}'::uuid[]),
  'staffOrder',ARRAY(SELECT m.principal_id FROM tw_identity.memberships m WHERE m.org_id=o.id AND m.status='active' AND m.principal_id<>o.owner_id ORDER BY m.joined_at,m.id))
 WHEN t.ends_at IS NOT NULL AND tw_billing_private.access_v1(o.id,p_actor)='active'
 THEN jsonb_build_object('fileBytes',t.file_bytes,'databaseBytes',t.database_bytes)
 ELSE '{}'::jsonb END
 FROM tw_identity.organizations o LEFT JOIN tw_billing_private.annual_term_v1(o.id) t ON true
 LEFT JOIN tw_billing_private.seat_preferences_v1 s ON s.org_id=o.id WHERE o.id=p_org
$summary$;


DO $checks$
BEGIN
 IF has_function_privilege('authenticated','tw_billing_private.subscription_summary_v1(uuid,uuid)','EXECUTE')
 OR EXISTS (SELECT 1 FROM tw_identity.organizations o WHERE
  tw_billing_private.subscription_summary_v1(o.id,null) - 'access' <> '{}'::jsonb)
 THEN RAISE EXCEPTION 'Restricted billing projection required'; END IF;
END
$checks$;
