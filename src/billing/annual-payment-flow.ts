// Server-only composition. No registration on the public Worker or direct browser calls.
// Each query must be parameterized, committed and return one row before resolving.
import {isQrPhOnly} from './qrph.ts';
import {randomUUID} from 'node:crypto';
import {checkedCheckoutConfig,createCheckoutCreation} from './checkout-creation.ts';
import {createPaymentReconciliation} from './payment-reconciliation.ts';
import {createPaymongoEventAuthenticator} from './paymongo-paid-event.ts';

type Config=Parameters<typeof createCheckoutCreation>[0] & {webhookSecret:string};
type Query=(sql:string,args:readonly unknown[])=>Promise<{rows:{value:unknown}[]}>;
type VerifiedOwner={organizationId:string;principalId:string};
type SavedPlan={version:number;revision:number;amount?:number};
export const stepSql='select tw_billing_private.annual_checkout_step_v1($1,$2,$3,$4,$5,$6,$7,$8,$9) as value';
export const settleSql='select tw_billing_private.settle_annual_checkout_v1($1,$2,$3,$4,$5,$6,$7,$8) as value';
const lookupSql=`select jsonb_build_object('merchantReference',merchant,'invoiceId',invoice_id,'checkoutId',checkout_id,
 'payableMinor',amount,'currency','PHP','createdAt',floor(extract(epoch from started))::bigint*1000,
 'ownerId',owner_id) as value from tw_billing_private.annual_checkout_claims_v1
 where invoice_id=$1 and merchant=$2 and checkout_id=$3 and bound`;
const fail=():never=>{throw Error('ANNUAL_PAYMENT_UNCONFIRMED');};

function annualConfig(input:Parameters<typeof checkedCheckoutConfig>[0]){
 const config=checkedCheckoutConfig(input);
 if(!isQrPhOnly(config.paymentMethods))return fail();
 return config;
}

function prepare(input:Config,clock:()=>number){
 try{
  const config=annualConfig(input);
  const {merchantReference,secretKey}=config;
  const {webhookSecret}=input;
  // The merchant reference is written to the database. It must never be a key.
  if(typeof webhookSecret!=='string'||webhookSecret===secretKey||webhookSecret===merchantReference||
   /^(?:sk|pk)_(?:test|live)_/.test(webhookSecret)||/^(?:sk|pk)_(?:test|live)_/.test(merchantReference))return fail();
  const authenticate=createPaymongoEventAuthenticator({merchantReference,webhookSecret,
   live:true,requireExplicitRefundDisputeEvidence:true},clock);
  return {config,authenticate};
 }catch{return fail();}
}

function committed(query:Query){
 return async(sql:string,values:unknown[])=>{
  const {rows}=await query(sql,values);
  if(rows.length!==1||rows[0].value==null)return fail();
  return rows[0].value;
 };
}

// With an authenticated notification inbox the private worker needs only the
// API credential. Webhook signing material stays with the receiver.
export function annualCheckoutStart(input:Parameters<typeof checkedCheckoutConfig>[0],query:Query,http:typeof fetch){
 const config=annualConfig(input);
 const merchant=config.merchantReference;
 if(/^(?:sk|pk)_(?:test|live)_/.test(merchant)||typeof query!=='function'||typeof http!=='function')return fail();
 const one=committed(query);
 // owner is resolved by trusted session middleware. The price and quantities
 // are always loaded by the database from the exact saved revision.
 async function begin(owner:VerifiedOwner,plan:SavedPlan,signal:AbortSignal,resumeInvoice?:string){
  try{
   const invoice=resumeInvoice??randomUUID(),{organizationId,principalId}=owner;
   const {revision,version}=plan;
   if(!Number.isSafeInteger(revision)||!Number.isSafeInteger(version)||revision<1||version<1)return fail();
   const step=(action:string,claim:string|null=null,id:string|null=null)=>
    one(stepSql,[action,organizationId,principalId,revision,version,invoice,merchant,claim,id]);
   async function checkedStep(action:'claim'|'resume'){
    const row=await step(action) as Record<string,unknown>;
    if(plan.amount!==undefined&&row.payableMinor!==plan.amount)return fail();
    return row;
   }
   const adapter=createCheckoutCreation(config,{
    claim:()=>checkedStep('claim'),resume:()=>checkedStep('resume'),
    observe:(_invoice,claim,_merchant,id)=>step('observe',claim,id),
    finish:(_invoice,claim,_payer,_merchant,id)=>step('finish',claim,id)
   },http);
   return await (resumeInvoice===undefined?adapter.create:adapter.resume)(invoice,principalId,signal);
  }catch{return fail();}
 }
 return begin;
}

export function annualPaymentFlow(input:Config,query:Query,http:typeof fetch,clock=Date.now){
 if(typeof query!=='function'||typeof http!=='function'||typeof clock!=='function')return fail();
 const {config,authenticate}=prepare(input,clock);
 const merchant=config.merchantReference;
 const one=committed(query);
 const begin=annualCheckoutStart(config,query,http);
 async function confirm(raw:Uint8Array,signature:string,signal:AbortSignal){
  try{
   if(signal.aborted)return fail();
   const event=authenticate(raw,signature);
   const row=await one(lookupSql,[event.invoiceId,merchant,event.checkoutId]) as Record<string,unknown>;
   if(signal.aborted||!row||row.invoiceId!==event.invoiceId||row.merchantReference!==merchant||
     typeof row.createdAt!=='number'||!Number.isSafeInteger(row.createdAt)||Date.parse(event.paidAt)<row.createdAt||
     typeof row.ownerId!=='string'||row.checkoutId!==event.checkoutId||
     row.payableMinor!==event.paidMinor||row.currency!==event.currency)return fail();
   const reconcile=createPaymentReconciliation(config,{
    target:async()=>row,
    settle:async(_owner,e)=>{
     if(e.paymentId!==event.paymentId||e.paidAt!==event.paidAt||e.paidMinor!==event.paidMinor||
       e.checkoutId!==event.checkoutId||e.invoiceId!==event.invoiceId||e.merchantReference!==merchant||
       e.currency!==event.currency||signal.aborted)return fail();
     return one(settleSql,[e.invoiceId,merchant,e.paymentId,e.checkoutId,event.eventId,e.paidMinor,e.currency,e.paidAt]);
    }
   },http,clock);
   const result=await reconcile(event.invoiceId,row.ownerId,signal);
   if(result.status!=='fulfilled')return fail();
   return result;
  }catch{return fail();}
 }
 return Object.freeze({begin,confirm});
}
