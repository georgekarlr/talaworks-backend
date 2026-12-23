// Optional coordination provider. No business records or transaction authority.
import {parseBillingRateRequest,type BillingRateDecision,type BillingRateProvider} from './billing-distributed-admission.ts';
export const BILLING_DO_REVIEWED=false as const;
export const BILLING_DO_POLICY=Object.freeze({windowMs:60000,total:60,commands:12});
const KEY='billing-rate-v1';
const fail=():never=>{throw Error('BILLING_COORDINATION_UNAVAILABLE');};
type Counter=Readonly<{version:1;start:number;last:number;total:number;commands:number}>;
type Store=Readonly<{transactionSync<T>(work:()=>T):T;kv:{get(key:string):unknown;put(key:string,value:unknown):void}}>;
export interface BillingRateNamespace{getByName(name:string):{consume(request:unknown):Promise<unknown>};}
export function createBillingDurableObjectProvider(config:Readonly<{namespace:BillingRateNamespace;reviewed?:boolean}>):BillingRateProvider{
 const namespace=config.namespace,enabled=config.reviewed===true;
 if(typeof namespace?.getByName!=='function')return fail();
 return Object.freeze({async consume(raw:unknown,signal:AbortSignal){
  if(!enabled)return fail();
  signal.throwIfAborted();
  const request=parseBillingRateRequest(raw);
  const result=await namespace.getByName(request.principalId).consume(request);
  signal.throwIfAborted();
  return result;
 }});
}
function parseCounter(raw:unknown):Counter{
 if(!raw||typeof raw!=='object'||Object.getPrototypeOf(raw)!==Object.prototype)return fail();
 const v=raw as Record<string,unknown>;
 if(Reflect.ownKeys(v).length!==5||v.version!==1||
 ![v.start,v.last,v.total,v.commands].every(x=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=0))return fail();
 const c=v as Counter;
 if(c.last<c.start||c.last-c.start>=BILLING_DO_POLICY.windowMs||c.total<1||c.total>BILLING_DO_POLICY.total||c.commands>c.total||c.commands>BILLING_DO_POLICY.commands)return fail();
 return c;
}
// Synchronous, atomic, bounded state; one fixed key per principal. No caller
// clock, reset operation, refund, external I/O, or automatic retry.
export function consumeBillingDurableRate(store:Store,objectName:string|undefined,raw:unknown,clock:()=>number=Date.now):BillingRateDecision{
 const request=parseBillingRateRequest(raw);
 if(objectName!==request.principalId)return fail();
 return store.transactionSync(()=>{
  const now=clock();
  if(!Number.isSafeInteger(now)||now<0)return fail();
  const stored=store.kv.get(KEY),previous=stored===undefined?null:parseCounter(stored);
  if(previous&&now<previous.last)return fail();
  const c=previous&&now-previous.start<BILLING_DO_POLICY.windowMs?previous:{version:1 as const,start:now,last:now,total:0,commands:0};
  const command=request.lane==='command';
  if(c.total>=BILLING_DO_POLICY.total||(command&&c.commands>=BILLING_DO_POLICY.commands))return Object.freeze({...request,status:'limited' as const});
  store.kv.put(KEY,{version:1,start:c.start,last:now,total:c.total+1,commands:c.commands+(command?1:0)});
  return Object.freeze({...request,status:'admitted' as const});
 });
}
