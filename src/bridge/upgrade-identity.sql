BEGIN;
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
COMMIT;
