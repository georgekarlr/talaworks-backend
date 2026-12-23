// Candidate only: deliberately not exported by any deployed Worker entrypoint.
// Requires a separately reviewed SQLite-backed namespace and private RPC binding.
import {DurableObject} from 'cloudflare:workers';
import {consumeBillingDurableRate} from './billing-durable-rate.ts';
export class BillingRateDurableObject extends DurableObject {
 consume(request:unknown){
  return consumeBillingDurableRate(this.ctx.storage,this.ctx.id.name,request);
 }
}
