// Internal RPC and Cron only. No public route or HTTP request handler.
import {WorkerEntrypoint} from 'cloudflare:workers';
import {runAnnualMonitor} from './annual-monitor-db.mjs';
import {ownerOperation} from './annual-owner-db.mjs';
import {privateCheckout,scheduledReconciliation} from './private-annual-runtime.ts';

export default class AnnualBilling extends WorkerEntrypoint {
  async ownerStep(input){return ownerOperation(this.env,"step",input);}
  async submitEvidence(input){await ownerOperation(this.env,"submit",input);}
  async annualCheckout(owner,command){
    return privateCheckout(this.env,owner,command);
  }
  async scheduled(){
    const result=this.env.TALAWORKS_MONITOR_REVIEWED==='true'?
      await runAnnualMonitor(this.env):await scheduledReconciliation(this.env);
    if(result.state==='complete'&&result.unresolved>0)throw Error('ANNUAL_PAYMENTS_UNRESOLVED');
  }
}
