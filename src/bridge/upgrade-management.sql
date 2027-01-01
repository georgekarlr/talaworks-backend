BEGIN;
-- Requires the v1 registry with provider and recovery support.
CREATE TABLE talabridge.enrollments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  client uuid NOT NULL REFERENCES talabridge.clients,
  identity_id uuid NOT NULL REFERENCES talabridge.links,
  requested_at bigint NOT NULL,
  grant_id uuid UNIQUE REFERENCES talabridge.grants,
  UNIQUE(client,identity_id)
);
CREATE TABLE talabridge.management_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  client uuid NOT NULL REFERENCES talabridge.clients,
  actor uuid NOT NULL, occurred_at bigint NOT NULL,
  action text NOT NULL CHECK(action IN ('register','grant','replace','revoke_grant','revoke_client')),
  grant_id uuid REFERENCES talabridge.grants,
  permissions text[], expires_at bigint
);
CREATE INDEX management_history ON talabridge.management_log(client,id DESC);
COMMIT;
