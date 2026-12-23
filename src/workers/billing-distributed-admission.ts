// Provider-neutral distributed rate admission, not a transaction lock or
// capacity ledger. A consumed admission is never refunded on HTTP failure.
import type {BillingReviewActor} from '../http/billing-review-service.ts';
export const BILLING_DISTRIBUTED_ADMISSION_REVIEWED=false as const;
export const BILLING_RATE_VERSION='2026.12-billing-rate-v1' as const;
export type BillingRateLane='read'|'command';
export type BillingRateRequest=Readonly<{version:typeof BILLING_RATE_VERSION;principalId:string;lane:BillingRateLane}>;
export type BillingRateDecision=Readonly<{version:typeof BILLING_RATE_VERSION;principalId:string;lane:BillingRateLane;status:'admitted'|'limited'}>;
export interface BillingRateProvider{
 // Atomically consume one request against the same principal across
 // instances and sessions. Enforce policy using provider-owned time/state.
 consume(request:BillingRateRequest,signal:AbortSignal):Promise<unknown>;
}
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const fail=():never=>{throw Error('BILLING_RATE_UNAVAILABLE');};
function record(v:unknown,keys:readonly string[]):Record<string,unknown>{
 if(!v||typeof v!=='object'||Object.getPrototypeOf(v)!==Object.prototype||Reflect.ownKeys(v).length!==keys.length||!keys.every(k=>Object.hasOwn(v,k)))return fail();
 return v as Record<string,unknown>;
}
export function parseBillingRateRequest(raw:unknown):BillingRateRequest{
 const v=record(raw,['version','principalId','lane']);
 if(v.version!==BILLING_RATE_VERSION||!id(v.principalId)||(v.lane!=='read'&&v.lane!=='command'))return fail();
 return Object.freeze({version:BILLING_RATE_VERSION,principalId:v.principalId,lane:v.lane});
}
export function createBillingDistributedAdmission(config:Readonly<{provider:BillingRateProvider;reviewed?:boolean}>){
 const provider=config.provider,enabled=config.reviewed===true;
 if(typeof provider?.consume!=='function')return fail();
 return Object.freeze({async admit(actor:BillingReviewActor,lane:BillingRateLane,signal:AbortSignal):Promise<boolean>{
  if(!enabled||!actor||!id(actor.sessionId))return fail();
  signal.throwIfAborted();
  const request=parseBillingRateRequest({version:BILLING_RATE_VERSION,principalId:actor.principalId,lane});
  const result=record(await provider.consume(request,signal),['version','principalId','lane','status']);
  signal.throwIfAborted();
  if(result.version!==request.version||result.principalId!==request.principalId||result.lane!==request.lane||(result.status!=='admitted'&&result.status!=='limited'))return fail();
  return result.status==='admitted';
 }});
}
export type BillingDistributedAdmission=ReturnType<typeof createBillingDistributedAdmission>;
