// Private support review. The caller supplies an independent, read-only
// refund ledger. Only the local fixture supplies this port at present.
// This module cannot request a refund or change a checkout.
import {createHmac} from 'node:crypto';
import {annualMerchant} from './annual-monitor.ts';

type Target=Readonly<{invoiceId:string;checkoutId:string;paymentId:string;payableMinor:number;paidAt:number}>;
type LedgerEntry=Target&{
 merchant:string;currency:string;method:string;status:string;disputed:boolean;
 refundId:string;refundedMinor:number;refundedAt:number;
};
type ReadRefund=(paymentId:string)=>Promise<LedgerEntry|null>;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const valid=(v:unknown,pattern:RegExp)=>typeof v==='string'&&pattern.test(v);
const refuse=():never=>{throw Error('LATE_PAYMENT_REVIEW_REQUIRED');};

export async function reviewLateRefund(env:{TALAWORKS_ANNUAL_PROOF_KEY:string},input:Target,
 caseId:string,read:ReadRefund,clock=Date.now){
 const key=env.TALAWORKS_ANNUAL_PROOF_KEY;
 const {invoiceId,checkoutId,paymentId,payableMinor,paidAt}={...input};
 if(!valid(key,/^[0-9a-f]{64}$/)||!valid(caseId,uuid)||!valid(invoiceId,uuid)||
    !valid(checkoutId,/^cs_[A-Za-z0-9_-]{1,150}$/)||!valid(paymentId,/^pay_[A-Za-z0-9_-]{1,150}$/)||
    !Number.isSafeInteger(payableMinor)||payableMinor<1||!Number.isSafeInteger(paidAt)||paidAt<1||
    typeof read!=='function')return refuse();
 const entry=await read(paymentId).catch(()=>null);
 const issued=Math.floor(clock()/1000);
 if(!entry||entry.merchant!==annualMerchant||entry.invoiceId!==invoiceId||entry.checkoutId!==checkoutId||
    entry.paymentId!==paymentId||entry.payableMinor!==payableMinor||entry.paidAt!==paidAt||
    entry.currency!=='PHP'||entry.method!=='qrph'||entry.disputed!==false||
    entry.status!=='completed'||entry.refundedMinor!==payableMinor||
    !valid(entry.refundId,/^[A-Za-z0-9_-]{8,128}$/)||!Number.isSafeInteger(issued)||
    !Number.isSafeInteger(entry.refundedAt)||entry.refundedAt<paidAt||entry.refundedAt>issued)return refuse();
 const envelope=JSON.stringify({type:'talaworks.annual.full-refund.v1',merchant:annualMerchant,caseId,
   invoice:invoiceId,checkout:checkoutId,payment:paymentId,amount:payableMinor,currency:'PHP',paid:paidAt,
   refund:entry.refundId,refunded:entry.refundedAt,issued});
 const mac=createHmac('sha256',Buffer.from(key,'hex')).update('tw-late-review-v1:'+envelope).digest('hex');
 return Object.freeze({envelope,mac});
}
