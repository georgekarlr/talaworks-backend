-- Read-only. Run as a monitoring role with pg_read_all_stats.
-- Blank visibility should never look like zero pressure.
with visibility as (
 select pg_has_role(current_user,'pg_read_all_stats','usage') as ok
), snapshot as (
 select count(*) filter(where backend_type='client backend') as clients,
        current_setting('max_connections')::int as max_connections,
        count(*) filter(where datname=current_database() and wait_event_type='Lock'
          and query_start < statement_timestamp()-interval '30 seconds') as waiting_queries,
        count(*) filter(where datname=current_database() and state like 'idle in transaction%'
          and xact_start < statement_timestamp()-interval '60 seconds') as stale_transactions
 from pg_stat_activity
)
select statement_timestamp() as observed_at,ok as visible,
 case when ok then clients end as clients, max_connections,
 case when ok then waiting_queries end as waiting_queries,
 case when ok then stale_transactions end as stale_transactions,
 array_remove(array[
   case when not ok then 'missing_visibility' end,
   case when ok and clients*5 >= max_connections*4 then 'connection_pressure' end,
   case when ok and waiting_queries>0 then 'lock_contention' end,
   case when ok and stale_transactions>0 then 'stale_transactions' end
 ],null) as alerts
from snapshot cross join visibility;
