// Inactive billing route inventory. No dispatcher registration or release.
import {PAYMENT_WEBHOOK_PATH} from '../billing/payment-webhook-ingress.ts';
export const BILLING_CONTRACT_VERSION='2026-11-30.v1';
export const BILLING_MAX_JSON_BYTES=1024;
export const BILLING_MAX_WEBHOOK_BYTES=262144;
const uuid='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
export const billingInvoiceId=new RegExp('^'+uuid+'$');
const status=new RegExp('^/api/v1/billing/invoices/('+uuid+')/status$');
export type BillingRoute=Readonly<
 {action:'status';method:'GET';kind:'user';invoiceId:string}|
 {action:'create'|'resume'|'reconcile';method:'POST';kind:'user'}|
 {action:'webhook';method:'POST';kind:'provider'}
>;
export function billingRoute(path:string):BillingRoute|undefined{
 const match=status.exec(path);
 if(match&&match[0]===path)return {action:'status',method:'GET',kind:'user',invoiceId:match[1]};
 switch(path){
  case '/api/v1/billing/checkout/create':return {action:'create',method:'POST',kind:'user'};
  case '/api/v1/billing/checkout/resume':return {action:'resume',method:'POST',kind:'user'};
  case '/api/v1/billing/reconcile':return {action:'reconcile',method:'POST',kind:'user'};
  case PAYMENT_WEBHOOK_PATH:return {action:'webhook',method:'POST',kind:'provider'};
 }
}
// Reserve exact namespace before compatibility fallback, including malformed
// or unrecognized billing paths. Existing legacy billing remains unchanged
// until canonical composition review resolves the route inventory.
export function billingNamespace(path:string){
 return path==='/api/v1/billing'||path.startsWith('/api/v1/billing/')||path===PAYMENT_WEBHOOK_PATH||path.startsWith(PAYMENT_WEBHOOK_PATH+'/');
}
export const BILLING_STATUS_VALUES=Object.freeze(['invoice-issued','checkout-review-required','payment-unconfirmed','fulfilled'] as const);
export type BillingStatus=Readonly<{invoiceId:string;payableMinor:number;currency:'PHP';status:typeof BILLING_STATUS_VALUES[number]}>;
export type BillingCheckout=Readonly<{invoiceId:string;checkoutUrl:string;status:'checkout-created'}>;
