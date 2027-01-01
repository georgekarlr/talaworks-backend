-- Install only in the native application database. The service role owns this
-- schema. Do not grant it to authenticated users, partners or web roles.
CREATE SCHEMA IF NOT EXISTS talabridge_native;
REVOKE ALL ON SCHEMA talabridge_native FROM PUBLIC;
CREATE TABLE talabridge_native.confirmations (
  operation uuid PRIMARY KEY,
  fingerprint text NOT NULL CHECK(length(fingerprint)=64),
  application uuid NOT NULL,
  receipt uuid,
  revision bigint NOT NULL CHECK(revision>0),
  committed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
REVOKE ALL ON talabridge_native.confirmations FROM PUBLIC;
