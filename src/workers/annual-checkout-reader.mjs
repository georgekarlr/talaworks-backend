import {WorkerEntrypoint} from 'cloudflare:workers';
import {annualWebhookHealth} from '../billing/webhook-readiness.ts';
import {reviewAnnualCheckout} from '../billing/annual-evidence.ts';

// Named service entrypoint only. No HTTP route or payment-creation operation.
export class AnnualCheckoutReader extends WorkerEntrypoint {
  async webhookHealth(){
    return annualWebhookHealth(this.env);
  }
  async reviewAnnualCheckout(target){
    try{return await reviewAnnualCheckout(this.env,target);}
    catch{throw Error('ANNUAL_PAYMENT_UNCONFIRMED');}
  }
}
