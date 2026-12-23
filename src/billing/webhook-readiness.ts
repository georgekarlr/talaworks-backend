import {timingSafeEqual} from 'node:crypto';
import {machineJsonRequest} from '../storage/machine-json-response.ts';

const expectedURL='https://talaworks-api.ceintelly.com/api/v1/webhooks/paymongo';
const events=['payment.paid','payment.failed','checkout_session.payment.paid'];
type Bindings={TALAWORKS_ANNUAL_WEBHOOK_ID:string;PAYMONGO_SECRET_KEY:string;PAYMONGO_WEBHOOK_SECRET:string};

// The provider can include the signing secret. Compare inside this Worker,
// never across the service binding, in a response, error, metric or log.
export async function annualWebhookHealth(env:Bindings,http=fetch){
  const id=env.TALAWORKS_ANNUAL_WEBHOOK_ID;
  if(!/^hook_[A-Za-z0-9_-]{1,128}$/.test(id)||!/^sk_live_[A-Za-z0-9_-]{8,256}$/.test(env.PAYMONGO_SECRET_KEY)||
     !env.PAYMONGO_WEBHOOK_SECRET)return 'configuration_missing';
  try{
    const raw=await machineJsonRequest(http,'https://api.paymongo.com/v1/webhooks/'+id,{
      method:'GET',headers:{authorization:'Basic '+btoa(env.PAYMONGO_SECRET_KEY+':'),accept:'application/json'}
    },65536,AbortSignal.timeout(12000)) as {data:{id:string;type:string;attributes:Record<string,unknown>}};
    const {data}=raw,attrs=data.attributes;
    if(data.id!==id||data.type!=='webhook'||attrs.url!==expectedURL||attrs.livemode!==true||attrs.status!=='enabled')
      return 'endpoint_mismatch';
    const selected=attrs.events;
    if(!Array.isArray(selected)||selected.length!==events.length||!events.every(e=>selected.includes(e)))return 'events_mismatch';
    if(typeof attrs.secret_key!=='string'||!attrs.secret_key||attrs.secret_key.includes('*'))return 'secret_unavailable';
    const a=Buffer.from(attrs.secret_key),b=Buffer.from(env.PAYMONGO_WEBHOOK_SECRET);
    return a.length===b.length&&timingSafeEqual(a,b)?'verified':'secret_mismatch';
  }catch{return 'read_failed';}
}
