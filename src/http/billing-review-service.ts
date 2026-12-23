// Synthetic review service boundary only. No live connection factory,
// privileged role, credential extraction, or payment transport is supplied.
import {parseBillingReviewCommand,projectBillingReviewReceipt,type BillingReviewCommand,type ReviewQuoteCommand} from './billing-review-contract.ts';
import {estimateStandardOrganization,STANDARD_PRICING_CATALOG} from '../domain/standard-pricing-catalog.ts';
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const id=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
const fail=():never=>{throw new Error('BILLING_REVIEW_UNAVAILABLE');};
const record=(x:unknown):Record<string,unknown>=>{
 if(!x||typeof x!=='object'||Array.isArray(x)||Object.getPrototypeOf(x)!==Object.prototype)return fail();
 return x as Record<string,unknown>;
};
const exact=(x:Record<string,unknown>,keys:readonly string[])=>Reflect.ownKeys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
export type BillingReviewActor=Readonly<{principalId:string;sessionId:string}>;
export type BillingReviewTransactionPort={
 // Implementations must revalidate the canonical session and payer inside a
 // serializable transaction; return only after commit. No live implementation.
 runCommitted(actor:BillingReviewActor,command:BillingReviewCommand,signal:AbortSignal):Promise<unknown>;
};
export function projectBillingReviewQuote(command:ReviewQuoteCommand,raw:unknown,now:number){
 const v=record(raw);
 if(!exact(v,['draftId','pricingVersion','currency','billableMembers','additionalDatabaseGb','managedStorageTb','interval','baseMonthlyCents','additionalMembersMonthlyCents','databaseMonthlyCents','managedStorageMonthlyCents','monthlyTotalCents','intervalTotalCents','includedDatabaseGb','totalDatabaseGb','expiresAt'])||
 !id(v.draftId)||v.pricingVersion!==STANDARD_PRICING_CATALOG.pricingVersion||v.currency!=='USD'||
 typeof v.billableMembers!=='number'||!Number.isSafeInteger(v.billableMembers)||v.billableMembers<1||v.billableMembers>10000||
 v.additionalDatabaseGb!==command.additionalDatabaseGb||v.managedStorageTb!==command.managedStorageTb||v.interval!==command.interval||
 typeof v.expiresAt!=='string'||!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(v.expiresAt)||!Number.isFinite(now))return fail();
 const expiry=Date.parse(v.expiresAt);
 if(!Number.isFinite(expiry)||new Date(expiry).toISOString()!==v.expiresAt||expiry<=now||expiry>now+15*60000)return fail();
 const estimate=estimateStandardOrganization({billableMembers:v.billableMembers,additionalDatabaseGb:command.additionalDatabaseGb,managedStorageTb:command.managedStorageTb,interval:command.interval});
 for(const key of ['baseMonthlyCents','additionalMembersMonthlyCents','databaseMonthlyCents','managedStorageMonthlyCents','monthlyTotalCents','intervalTotalCents','includedDatabaseGb','totalDatabaseGb'] as const)if(v[key]!==estimate[key])return fail();
 return Object.freeze({...projectBillingReviewReceipt(command,v.draftId),pricingVersion:estimate.pricingVersion,currency:estimate.currency,billableMembers:v.billableMembers,additionalDatabaseGb:command.additionalDatabaseGb,managedStorageTb:command.managedStorageTb,interval:command.interval,baseMonthlyCents:estimate.baseMonthlyCents,additionalMembersMonthlyCents:estimate.additionalMembersMonthlyCents,databaseMonthlyCents:estimate.databaseMonthlyCents,managedStorageMonthlyCents:estimate.managedStorageMonthlyCents,monthlyTotalCents:estimate.monthlyTotalCents,intervalTotalCents:estimate.intervalTotalCents,includedDatabaseGb:estimate.includedDatabaseGb,totalDatabaseGb:estimate.totalDatabaseGb,expiresAt:v.expiresAt});
}
export function createBillingReviewService(port:BillingReviewTransactionPort,clock:()=>number=Date.now){
 return Object.freeze({
  async execute(raw:unknown,verifyActor:()=>Promise<BillingReviewActor>,signal:AbortSignal){
   const command=parseBillingReviewCommand(raw);
   signal.throwIfAborted();
   const actor=await verifyActor();
   if(!actor||!id(actor.principalId)||!id(actor.sessionId))return fail();
   signal.throwIfAborted();
   const result=await port.runCommitted(Object.freeze({principalId:actor.principalId,sessionId:actor.sessionId}),command,signal);
   signal.throwIfAborted();
   // No retries after unknown commit outcome. Only a future explicit exact
   // replay may recover the draft; never infer success from a failed response.
   if(command.kind==='quote')return projectBillingReviewQuote(command,result,clock());
   const row=record(result);
   if(!exact(row,['draftId']))return fail();
   return projectBillingReviewReceipt(command,row.draftId);
  }
 });
}
