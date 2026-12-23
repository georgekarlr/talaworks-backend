-- Exactly one row. No raw API responses, environment values or payer data.
CREATE TABLE IF NOT EXISTS annual_monitor_health (
 singleton INTEGER PRIMARY KEY CHECK (singleton=1),
 checked_at INTEGER NOT NULL,
 database_status TEXT NOT NULL,
 webhook_status TEXT NOT NULL
) STRICT;
