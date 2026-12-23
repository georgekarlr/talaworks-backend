-- One-time additive D1 migration after paymongo-notifications.d1.sql.
-- Prior events remain unlinked. No amount, payer or raw body is backfilled.
ALTER TABLE paymongo_notifications ADD COLUMN annual_version INTEGER NOT NULL DEFAULT 0 CHECK(annual_version IN (0,1));
ALTER TABLE paymongo_notifications ADD COLUMN annual_invoice TEXT;
ALTER TABLE paymongo_notifications ADD COLUMN annual_checkout TEXT;
ALTER TABLE paymongo_notifications ADD COLUMN annual_match TEXT;
ALTER TABLE paymongo_notifications ADD COLUMN annual_done INTEGER NOT NULL DEFAULT 0 CHECK(annual_done IN (0,1));
CREATE INDEX annual_pending_links ON paymongo_notifications(annual_invoice,event_id)
 WHERE live=1 AND annual_invoice IS NOT NULL AND annual_done=0;
CREATE INDEX annual_hosted_links ON paymongo_notifications(annual_invoice,annual_checkout,payment_id)
 WHERE live=1 AND annual_invoice IS NOT NULL;
