import {Client} from 'pg';
const step='select tw_annual_monitoring.owner_command_v1($1,$2) as value';
const storage='select tw_annual_monitoring.storage_claim_v1($1,$2) as value';
const submit='insert into tw_annual_monitoring.evidence_v1(envelope,mac) values ($1,$2) on conflict do nothing';
export async function ownerOperation(env,operation,input,connect=config=>new Client(config)){
  const pool=env.TALAWORKS_BILLING_DB;
  if(env.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED!=='true'||env.TALAWORKS_MONITOR_REVIEWED!=='true'||
     !pool||!['step','submit'].includes(operation)||typeof input?.envelope!=='string'||
     input.envelope.length<80||input.envelope.length>1024||typeof input.mac!=='string'||!/^[0-9a-f]{64}$/.test(input.mac))
    throw Error('ANNUAL_OWNER_CLOSED');
  let client;
  try{
    const isStorage=operation==='step'&&JSON.parse(input.envelope)?.action==='storage';
    if(isStorage&&env.TALAWORKS_STORAGE_CHECKOUT_REVIEWED!=='true')throw Error();
    client=connect({connectionString:pool.connectionString,connectionTimeoutMillis:8000,query_timeout:10000});
    client.on('error',()=>{});
    await client.connect();
    const result=await client.query(isStorage?storage:operation==='step'?step:submit,[input.envelope,input.mac]);
    if(operation==='submit')return;
    if(result.rows.length!==1||result.rows[0].value==null)throw Error();
    return result.rows[0].value;
  }catch{throw Error('ANNUAL_OWNER_UNAVAILABLE');}
  finally{if(client)await client.end().catch(()=>{});}
}
