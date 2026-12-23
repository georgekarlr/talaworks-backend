// The only connection is to a dedicated non-administrative Hyperdrive pool.
import {Client} from 'pg';
import {recoverAnnualNotifications} from '../billing/annual-notification-recovery.ts';
import {monitorAnnualClaims} from '../billing/annual-monitor.ts';

export async function runAnnualMonitor(env){
  const {TALAWORKS_BILLING_DB:pool,PAYMONGO_NOTIFICATIONS:journal,TALAWORKS_CHECKOUT_READER:reader}=env;
  if(!pool||!journal||!reader||!['true','false'].includes(env.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED))throw Error('MONITOR_UNAVAILABLE');
  const result=await reader.webhookHealth().catch(()=>'unavailable');
  const statuses=['configuration_missing','endpoint_mismatch','events_mismatch','secret_unavailable','verified','secret_mismatch','read_failed'];
  const health=statuses.includes(result)?result:'unavailable';
  const record=async state=>{
    const saved=await journal.prepare(`INSERT INTO annual_monitor_health(singleton,checked_at,database_status,webhook_status)
      VALUES(1,unixepoch(),?,?) ON CONFLICT(singleton) DO UPDATE SET checked_at=excluded.checked_at,
      database_status=excluded.database_status,webhook_status=excluded.webhook_status`).bind(state,health).run();
    if(!saved.success)throw Error('MONITOR_HEALTH_UNAVAILABLE');
  };
  let state='connection_failed';
  let client;
  try{
    client=new Client({connectionString:pool.connectionString,connectionTimeoutMillis:8000,query_timeout:10000});
    client.on('error',()=>{});
    await client.connect();
    state='role_failed';
    const check=await client.query("select current_user='tw_annual_monitor' and session_user=current_user and not has_schema_privilege(current_user,'tw_billing_private','USAGE') as limited");
    if(check.rows[0]?.limited!==true)throw Error('MONITOR_ROLE');
    state='batch_failed';
    const batch=await monitorAnnualClaims(journal,(sql,args)=>client.query(sql,args),reader);
    state=batch.state==='busy'?'busy':'connected';
    if(batch.state==='complete'&&env.TALAWORKS_ANNUAL_RECOVERY_REVIEWED==='true'){
      const recovered=await recoverAnnualNotifications(journal,(sql,args)=>client.query(sql,args),reader);
      if(recovered.state==='complete')return {...batch,checked:batch.checked+recovered.checked,
        unresolved:batch.unresolved+recovered.unresolved,more:batch.more||recovered.more};
    }
    return batch;
  }catch{throw Error('ANNUAL_MONITOR_UNAVAILABLE');}
  finally{
    if(client)await client.end().catch(()=>{});
    await record(state);
  }
}
