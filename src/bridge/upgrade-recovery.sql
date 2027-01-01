-- Existing v1 registry only. Old pending operations have no native transaction
-- evidence. Keep them in manual reconciliation mode. Apply once before upgrade.
BEGIN;
ALTER TABLE talabridge.commands
  ADD COLUMN operation uuid UNIQUE NOT NULL DEFAULT gen_random_uuid(),
  ADD COLUMN native_atomic boolean NOT NULL DEFAULT false,
  ADD COLUMN grant_id uuid REFERENCES talabridge.grants;
CREATE INDEX pending_confirmations ON talabridge.commands(operation)
  WHERE completed_at IS NULL AND native_atomic;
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
COMMIT;
