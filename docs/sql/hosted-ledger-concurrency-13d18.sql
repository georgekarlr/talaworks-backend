-- 13D18: shorten held-capacity queries without changing the ledger authority.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
CREATE INDEX storage_attempts_v2_held_capacity_idx
 ON tw_identity.storage_attempts_v2 (destination_id) INCLUDE (expected_bytes)
 WHERE published_at IS NULL AND cleaned_at IS NULL;
