-- Install in an isolated, private database. Only the bridge service has access.
-- Registration keys are public verification keys. Revocation is terminal.
CREATE SCHEMA IF NOT EXISTS talabridge;
REVOKE ALL ON SCHEMA talabridge FROM PUBLIC;
CREATE TABLE talabridge.clients (
  id uuid PRIMARY KEY, registration jsonb NOT NULL, revoked boolean NOT NULL DEFAULT false
);
CREATE TABLE talabridge.oidc_flows (
  state_digest text PRIMARY KEY,
  binding_digest text NOT NULL,
  profile text NOT NULL,
  client uuid NOT NULL REFERENCES talabridge.clients,
  nonce text NOT NULL,
  verifier text NOT NULL,
  principal uuid,
  expires_at bigint NOT NULL
);
CREATE INDEX oidc_expiry ON talabridge.oidc_flows(expires_at);
CREATE TABLE talabridge.links (
  id uuid PRIMARY KEY, issuer text NOT NULL, tenant text NOT NULL, subject text NOT NULL,
  principal uuid NOT NULL, linked_at bigint NOT NULL, revoked boolean NOT NULL DEFAULT false
);
CREATE UNIQUE INDEX active_identity ON talabridge.links(issuer,tenant,subject) WHERE NOT revoked;
CREATE TABLE talabridge.grants (
  id uuid PRIMARY KEY, client uuid NOT NULL REFERENCES talabridge.clients,
  identity_id uuid NOT NULL REFERENCES talabridge.links, permissions text[] NOT NULL,
  expires_at bigint NOT NULL, revoked boolean NOT NULL DEFAULT false
);
CREATE UNIQUE INDEX active_grant ON talabridge.grants(client,identity_id) WHERE NOT revoked;
CREATE TABLE talabridge.proofs (
  digest text PRIMARY KEY, expires_at bigint NOT NULL
);
CREATE TABLE talabridge.sessions (
  digest text PRIMARY KEY, grant_id uuid NOT NULL REFERENCES talabridge.grants,
  expires_at bigint NOT NULL
);
CREATE INDEX session_expiry ON talabridge.sessions(expires_at);
CREATE INDEX proof_expiry ON talabridge.proofs(expires_at);
CREATE TABLE talabridge.commands (
  client uuid NOT NULL REFERENCES talabridge.clients, principal uuid NOT NULL,
  intent uuid NOT NULL, fingerprint text NOT NULL, application uuid NOT NULL,
  action text NOT NULL, started_at bigint NOT NULL, completed_at bigint, receipt uuid,
  operation uuid UNIQUE NOT NULL DEFAULT gen_random_uuid(),
  native_atomic boolean NOT NULL DEFAULT false, grant_id uuid REFERENCES talabridge.grants,
  PRIMARY KEY(client,principal,intent)
);
CREATE INDEX pending_confirmations ON talabridge.commands(operation)
  WHERE completed_at IS NULL AND native_atomic;
CREATE TABLE talabridge.events (
  id uuid PRIMARY KEY, sequence bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  grant_id uuid NOT NULL REFERENCES talabridge.grants, application uuid NOT NULL,
  action text NOT NULL, revision bigint NOT NULL, created_at bigint NOT NULL,
  attempts integer NOT NULL DEFAULT 0, next_at bigint NOT NULL,
  status text NOT NULL DEFAULT 'queued' CHECK(status IN ('queued','sent','denied','failed'))
);
CREATE INDEX pending_events ON talabridge.events(next_at) WHERE status='queued';
-- Consumer-side inbox, owned by the receiving partner in its own database.
CREATE TABLE talabridge.inbox (
  client uuid NOT NULL, application uuid NOT NULL, sequence bigint NOT NULL,
  revision bigint NOT NULL, event uuid NOT NULL, PRIMARY KEY(client,application)
);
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
-- Account decisions are independent of owner actions. Keep proofs and provider
-- identifiers out of this history. The link already identifies the account.
CREATE TABLE talabridge.identity_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  identity_id uuid NOT NULL REFERENCES talabridge.links,
  actor uuid NOT NULL,
  client uuid REFERENCES talabridge.clients,
  action text NOT NULL CHECK(action IN ('link','enroll','unlink')),
  occurred_at bigint NOT NULL,
  CHECK((action='unlink')=(client IS NULL))
);
CREATE INDEX identity_history ON talabridge.identity_log(identity_id,id DESC);
