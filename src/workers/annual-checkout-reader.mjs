import {WorkerEntrypoint} from 'cloudflare:workers';
import {annualWebhookHealth} from '../billing/webhook-readiness.ts';
import {reviewAnnualNotification} from '../billing/annual-notification-recovery.ts';
import {reviewAnnualCheckout} from '../billing/annual-evidence.ts';

// Named service entrypoint only. No HTTP route or payment-creation operation.
export class AnnualCheckoutReader extends WorkerEntrypoint {
  async webhookHealth(){
    return annualWebhookHealth(this.env);
  }
  async reviewAnnualNotification(target){
    if(this.env.TALAWORKS_ANNUAL_RECOVERY_REVIEWED!=='true')throw Error('ANNUAL_RECOVERY_CLOSED');
    try{return await reviewAnnualNotification(this.env,target);}
    catch{throw Error('ANNUAL_NOTIFICATION_UNCONFIRMED');}
  }
  async reviewAnnualCheckout(target){
    try{return await reviewAnnualCheckout(this.env,target);}
    catch{throw Error('ANNUAL_PAYMENT_UNCONFIRMED');}
  }
}
