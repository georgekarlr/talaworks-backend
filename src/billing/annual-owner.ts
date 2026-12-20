import {createHmac} from 'node:crypto';
import {annualMethods} from './qrph.ts';
import {checkedCheckoutConfig} from './checkout-creation.ts';
import {annualCheckoutStart,stepSql} from './annual-payment-flow.ts';
import {annualMerchant,checkedTarget,type Target} from './annual-monitor.ts';
import {reviewAnnualCheckout} from './annual-evidence.ts';
import {AwaitingNotification,type OwnerCheckout} from './annual-checkout-service.ts';

type Signed={envelope:string;mac:string};
type OwnerStore={
  ownerStep:(value:Signed)=>Promise<unknown>;
  submitEvidence:(value:Signed)=>Promise<void>;
};
type Env=Parameters<typeof reviewAnnualCheckout>[0]&{
  TALAWORKS_ANNUAL_BILLING:OwnerStore;
  PAYMONGO_METHODS:string;
  TALAWORKS_STORAGE_CHECKOUT_REVIEWED?:string;
};
type Pending=Target&{version:number;revision:number;bound:boolean};
const denied=():never=>{throw Error('ANNUAL_OWNER_UNAVAILABLE');};

// Only the authenticated HTTP handler constructs commands. The private service
// receives a signed operation, never a bearer token, a key or a SQL statement.
export function ownerService(env:Env,http=fetch):OwnerCheckout{
 const store=env.TALAWORKS_ANNUAL_BILLING;
 const key=env.TALAWORKS_ANNUAL_PROOF_KEY;
 if(!store||typeof store.ownerStep!=='function'||typeof store.submitEvidence!=='function'||
    !env.PAYMONGO_NOTIFICATIONS||!/^[0-9a-f]{64}$/.test(key))return denied();
 const config=checkedCheckoutConfig({merchantReference:annualMerchant,secretKey:env.PAYMONGO_SECRET_KEY,
   paymentMethods:annualMethods(env.PAYMONGO_METHODS)});
 const storageAvailable=env.TALAWORKS_STORAGE_CHECKOUT_REVIEWED==='true';
 return {storageAvailable,async execute(owner,command,signal){
   const {organizationId,principalId}=owner;
   const send=async(fields:Record<string,unknown>)=>{
     const envelope=JSON.stringify({type:'talaworks.annual.owner.v1',organizationId,principalId,
       amount:command.amount,issued:Math.floor(Date.now()/1000),...fields});
     const mac=createHmac('sha256',Buffer.from(key,'hex')).update('tw-owner-v1:'+envelope).digest('hex');
     return store.ownerStep({envelope,mac});
   };
   const begin=annualCheckoutStart(config,async(sql,args)=>{
     const [action,org,actor,revision,version,invoice,merchant,claim,checkout]=args;
     if(sql!==stepSql||merchant!==annualMerchant||org!==organizationId||actor!==principalId)return denied();
     const lastInvoice=command.action==='start'?command.lastInvoice:undefined;
     const storage=action==='claim'&&command.action==='start'?command.storage:undefined;
     if(storage&&!storageAvailable)return denied();
     const value=await send({action:storage?'storage':action,revision,version,invoice,claim,checkout,lastInvoice,storage});
     return {rows:[{value}]};
   },http);
   const open=async(plan:{revision:number;version:number},invoice?:string)=>{
     const {checkoutUrl}=await begin(owner,{revision:plan.revision,version:plan.version,amount:command.amount},signal,invoice);
     return {organizationId,status:'checkout' as const,checkoutUrl};
   };
   signal.throwIfAborted();
   if(command.action==='start'){
     if(command.lastInvoice===undefined)return denied();
     return open(command);
   }
   const pending=await send({action:'lookup',started:command.started}) as Pending;
   signal.throwIfAborted();
   if(pending?.payableMinor!==command.amount)return denied();
   if(pending.checkoutId===null)return {organizationId,status:'waiting'};
   const target=checkedTarget(pending);
   const review=await reviewAnnualCheckout(env,target,http).catch(error=>{
     if(error instanceof AwaitingNotification)return {status:'waiting' as const};
     throw error;
   });
   signal.throwIfAborted();
   if(review.status==='verified'){
     if(pending.bound!==true)return denied();
     await store.submitEvidence({envelope:review.envelope,mac:review.mac});
     // Only the receipt returned by the authenticated status RPC proves settlement.
     return {organizationId,status:'processing'};
   }
   if(command.action==='resume'&&(review.status==='resume'||review.status==='retry'))
     return open(pending,target.invoiceId);
   return {organizationId,status:review.status};
 }};
}
