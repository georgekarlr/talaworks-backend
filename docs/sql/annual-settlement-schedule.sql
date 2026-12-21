-- The scheduled job executes as the installing administrator. Never grant
-- the monitor permission to run the job, modify the schedule or read keys.
SET LOCAL lock_timeout='3s';
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE POLICY no_direct_verifier_access ON tw_annual_monitoring.verifier_v1
  AS RESTRICTIVE FOR ALL TO PUBLIC USING (false) WITH CHECK (false);
CREATE POLICY no_direct_outcomes_access ON tw_annual_monitoring.outcomes_v1
  AS RESTRICTIVE FOR ALL TO PUBLIC USING (false) WITH CHECK (false);
DO $setup$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
    OR NOT EXISTS(SELECT FROM tw_annual_monitoring.verifier_v1 WHERE singleton)
    OR EXISTS(SELECT FROM cron.job WHERE jobname='talaworks-verified-annual-v1')
 THEN RAISE EXCEPTION 'Invalid settlement setup'; END IF;
 PERFORM cron.schedule('talaworks-verified-annual-v1','* * * * *',
   'SET statement_timeout=''35s''; SET lock_timeout=''3s''; SELECT tw_annual_monitoring.process_v1();');
END $setup$;
