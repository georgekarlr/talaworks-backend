-- Isolated delivery receipts. Only the Worker has a binding. No customer,
-- amount, payment instrument, raw payload, signature or entitlement data.
CREATE TABLE IF NOT EXISTS paymongo_notifications (
  live INTEGER NOT NULL CHECK (live IN (0,1)),
  event_id TEXT NOT NULL,
  payment_id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('payment.paid','payment.failed')),
  created_at INTEGER NOT NULL,
  received_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (live,event_id)
) STRICT, WITHOUT ROWID;
