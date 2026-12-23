// Separate annual profile. Service configuration and existing gates still apply.
import {env} from 'cloudflare:workers';
import {bindCheckout} from '../http/annual-checkout.ts';
import {availableOwnerService} from './annual-owner-edge.ts';
import {createCompatibilityWorker} from './compatibility-runtime.ts';
import {paymongoPath,receivePaymongo} from './paymongo-webhook.mjs';

const {worker}=createCompatibilityWorker(env,bindCheckout(availableOwnerService(env)));
export {AnnualCheckoutReader} from './annual-checkout-reader.mjs';

export default {
 async fetch(request:Request,bindings:unknown,ctx:unknown):Promise<Response>{
  if(new URL(request.url).pathname===paymongoPath)return receivePaymongo(request,bindings);
  return worker.fetch(request,bindings,ctx);
 }
};
