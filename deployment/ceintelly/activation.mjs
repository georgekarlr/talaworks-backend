// Runs on the TalaWorks account boundary. Only this worker holds the RPC credential.
import {activationRetry} from './operations.mjs';
export const readSummary=env=>call(env,'tw_notice_summary_v1',{});
export const noticeRpc=(env,p)=>call(env,'tw_notices_v1',p);
export const lifecycleRpc=(env,p)=>call(env,'tw_lifecycle_v1',p);
export const teamRpc=(env,p)=>call(env,'tw_billing_team',p);
export const termRpc=(env,p)=>call(env,'tw_renewal_v2',p);
export const local=(env,p)=>call(env,'tw_ceintelly_v1',p);
export const billingRpc=(env,p)=>call(env,'tw_ceintelly_billing_v1',p);
async function call(env,rpc,p){
  if(!env.TW_TOKEN||!env.SUPABASE_PUBLISHABLE_KEY)throw Error('Activation configuration unavailable');
  const res=await fetch('https://aqrhqluszkaljzcfogdo.supabase.co/rest/v1/rpc/'+rpc,{
    method:'POST',redirect:'manual',signal:AbortSignal.timeout(8000),
    headers:{'Content-Type':'application/json',apikey:env.SUPABASE_PUBLISHABLE_KEY,'x-tw-collection':env.TW_TOKEN},
    body:JSON.stringify({p})
  });
  if(rpc==='tw_billing_team'&&[401,403,429].includes(res.status))
    throw Object.assign(Error('Billing read unavailable'),{status:res.status});
  if(res.redirected||!res.ok)throw Error('Activation needs reconciliation');
  return res.json();
}

export async function deliver(env,apply=local){
  const pending=await env.ORDERS.pending();
  for(const o of pending){
    let phase='validation';
    try{
      if(o.state!=='paid'||o.purpose!=='annual'||!o.payment||!o.paidAt||o.delivered)continue;
      const {account_id,organization_id,idempotency_key}=o;
      if(!account_id||!organization_id||!/^[a-f0-9]{64}$/.test(idempotency_key))throw Error('Missing binding');
      const identity={account_id,organization_id,idempotency_key};
      const settle=[2,3].includes(o.plan?.version)?termRpc:apply;
      phase='grant';
      const result=await settle(env,{action:'settle',...identity,id:o.id,intent:o.intent,ref:o.ref,plan:o.plan,
        amount:o.amount,paidAt:o.paidAt,payment:o.payment,event:o.event});
      if(result.applied!==o.id||result.payment!==o.payment)throw Error('Wrong receipt');
      phase='acknowledgement';
      await env.ORDERS.applied(o.id,o.ref,o.payment,identity);
    }catch{
      console.warn('TalaWorks delivery requires retry',o.id);
      await activationRetry(env,o,phase);
    }
  }
}
