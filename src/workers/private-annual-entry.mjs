// Internal RPC and Cron only. No public route or HTTP request handler.
import {WorkerEntrypoint} from 'cloudflare:workers';
import {privateCheckout,scheduledReconciliation} from './private-annual-runtime.ts';

export default class AnnualBilling extends WorkerEntrypoint {
  async annualCheckout(owner,command){
    return privateCheckout(this.env,owner,command);
  }
  async scheduled(){
    const result=await scheduledReconciliation(this.env);
    if(result.state==='complete'&&result.unresolved>0)throw Error('ANNUAL_PAYMENTS_UNRESOLVED');
  }
}
