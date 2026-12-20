-- Run as database owner. Provision the login password separately through the
-- private connector, never as part of this migration or in version control.
SET LOCAL lock_timeout='3s';
CREATE ROLE tw_annual_monitor NOLOGIN NOINHERIT NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 6;
ALTER ROLE tw_annual_monitor SET search_path TO pg_catalog;
ALTER ROLE tw_annual_monitor SET statement_timeout TO '8s';
ALTER ROLE tw_annual_monitor SET idle_in_transaction_session_timeout TO '10s';
GRANT CONNECT ON DATABASE postgres TO tw_annual_monitor;
CREATE SCHEMA tw_annual_monitoring AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA tw_annual_monitoring FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA tw_annual_monitoring TO tw_annual_monitor;

-- Deliberately project only the data needed to check a bound checkout.
-- No identity, contact, organization, request or payment-instrument fields.
CREATE VIEW tw_annual_monitoring.pending_v1 WITH (security_barrier=true) AS
 SELECT c.invoice_id, c.checkout_id, c.amount,
        floor(extract(epoch from c.started))::bigint*1000 AS created_ms
 FROM tw_billing_private.annual_checkout_claims_v1 c
 WHERE c.merchant='talaworks-annual-v1' AND c.bound AND NOT c.settled
   AND c.checkout_id IS NOT NULL
   AND EXISTS (SELECT 1 FROM tw_identity.organizations o
     JOIN tw_identity.memberships m ON o.id=m.org_id AND o.owner_id=m.principal_id
     WHERE o.id=c.org_id AND o.owner_id=c.owner_id AND o.status='active' AND m.status='active');
REVOKE ALL ON tw_annual_monitoring.pending_v1 FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON tw_annual_monitoring.pending_v1 TO tw_annual_monitor;
