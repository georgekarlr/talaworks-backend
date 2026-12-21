-- No provider payloads. A lease and a resume point for each merchant.
CREATE TABLE IF NOT EXISTS annual_reconciliation_runs (
  merchant TEXT PRIMARY KEY,
  after_invoice TEXT,
  lease TEXT,
  leased_until INTEGER NOT NULL DEFAULT 0,
  finished_at INTEGER,
  checked INTEGER NOT NULL DEFAULT 0,
  confirmed INTEGER NOT NULL DEFAULT 0,
  unresolved INTEGER NOT NULL DEFAULT 0
) STRICT, WITHOUT ROWID;
