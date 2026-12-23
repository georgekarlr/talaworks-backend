// Inert contract for future trusted billing review transport.
// Never use caller-supplied identity, rate, staff count or payment state.
// No route, database adapter, credential handling or activation is registered.
export const BILLING_REVIEW_CONTRACT_VERSION='2026.12-billing-review-v1' as const;
export const BILLING_REVIEW_SERVING_REVIEWED=false as const;
const UUID=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const isId=(v:unknown):v is string=>typeof v==='string'&&UUID.test(v);
const isQuantity=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0&&v<=100000;
const invalid=():never=>{throw new RangeError('Invalid billing review contract');};
const object=(v:unknown):Record<string,unknown>=>{
 if(v===null||typeof v!=='object'||Array.isArray(v))return invalid();
 const proto=Object.getPrototypeOf(v);
 if(proto!==Object.prototype&&proto!==null)return invalid();
 return v as Record<string,unknown>;
};
const exact=(v:Record<string,unknown>,keys:readonly string[])=>Reflect.ownKeys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
export type ReviewQuoteCommand=Readonly<{kind:'quote';organizationId:string;accountId:string;contractId:string;requestId:string;additionalDatabaseGb:number;managedStorageTb:number;interval:'monthly'|'annual'}>;
export type ReviewInvoiceCommand=Readonly<{kind:'confirm-invoice';organizationId:string;accountId:string;quoteId:string;requestId:string;confirm:true}>;
export type BillingReviewCommand=ReviewQuoteCommand|ReviewInvoiceCommand;
export function parseBillingReviewCommand(raw:unknown):BillingReviewCommand{
 const v=object(raw);
 if(!isId(v.organizationId)||!isId(v.accountId)||!isId(v.requestId))return invalid();
 if(v.kind==='quote'){
  if(!exact(v,['kind','organizationId','accountId','contractId','requestId','additionalDatabaseGb','managedStorageTb','interval'])||
   !isId(v.contractId)||!isQuantity(v.additionalDatabaseGb)||!isQuantity(v.managedStorageTb)||(v.interval!=='monthly'&&v.interval!=='annual'))return invalid();
  return Object.freeze({kind:'quote',organizationId:v.organizationId,accountId:v.accountId,contractId:v.contractId,requestId:v.requestId,additionalDatabaseGb:v.additionalDatabaseGb,managedStorageTb:v.managedStorageTb,interval:v.interval});
 }
 if(v.kind==='confirm-invoice'){
  if(!exact(v,['kind','organizationId','accountId','quoteId','requestId','confirm'])||!isId(v.quoteId)||v.confirm!==true)return invalid();
  return Object.freeze({kind:'confirm-invoice',organizationId:v.organizationId,accountId:v.accountId,quoteId:v.quoteId,requestId:v.requestId,confirm:true});
 }
 return invalid();
}
export function projectBillingReviewReceipt(command:BillingReviewCommand,draftId:unknown){
 if(!isId(draftId))return invalid();
 return Object.freeze({contractVersion:BILLING_REVIEW_CONTRACT_VERSION,kind:command.kind,organizationId:command.organizationId,accountId:command.accountId,requestId:command.requestId,draftId,status:'review-draft' as const,payable:false as const});
}
