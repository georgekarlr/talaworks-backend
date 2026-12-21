// Server-only authenticated checkout readback.
// No public route, database transport, live request on import or synthetic
// webhook event ID. Ports must be trusted and transactionally committed.
import {isQrPhOnly,isQrPhSource} from './qrph.ts';
import {machineJsonRequest} from '../storage/machine-json-response.ts';
import type {ApprovedCheckout} from './paymongo-paid-event.ts';

const fail=():never=>{throw Error('PAYMENT_RECONCILIATION_UNCONFIRMED');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const checkoutId=/^cs_[A-Za-z0-9_-]{1,150}$/;
const paymentId=/^pay_[A-Za-z0-9_-]{1,150}$/;
const merchant=/^[A-Za-z0-9._:-]{1,160}$/;
const endpoint='https://api.paymongo.com/v1/checkout_sessions/';
type Config=Readonly<{merchantReference:string;secretKey:string;paymentMethods?:readonly string[]}>;
export type ReadbackEvidence=Readonly<{
 invoiceId:string;merchantReference:string;checkoutId:string;paymentId:string;
 paidMinor:number;currency:'PHP';paidAt:string;source:'provider-readback';
}>;
type Ports=Readonly<{
 target:(invoiceId:string,payerId:string,merchantReference:string)=>Promise<unknown>;
 settle:(payerId:string,evidence:ReadbackEvidence)=>Promise<unknown>;
}>;
const positive=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
function obj(value:unknown):Record<string,unknown>{
 if(!value||typeof value!=='object'||Array.isArray(value))return fail();
 return value as Record<string,unknown>;
}
function readTarget(value:unknown,invoiceId:string,merchantReference:string):ApprovedCheckout{
 const v=obj(value);
 if(v.invoiceId!==invoiceId||v.merchantReference!==merchantReference||typeof v.checkoutId!=='string'||!checkoutId.test(v.checkoutId)||
 !positive(v.payableMinor)||v.currency!=='PHP'||!positive(v.createdAt))return fail();
 return Object.freeze({invoiceId,merchantReference,checkoutId:v.checkoutId,payableMinor:v.payableMinor,currency:'PHP',createdAt:v.createdAt});
}
// Only called on a successful authenticated server GET of the exact stored
// session. The session can remain active even after payment; status alone
// is not payment evidence. Missing or ambiguous payment arrays fail closed.
function project(raw:unknown,expected:ApprovedCheckout,now:number,method?:'qrph'):ReadbackEvidence|'waiting'|'retry'|'resume'|'expired'{
 const result=inspectCheckout(raw,expected,now,method);
 if(typeof result!=='string'&&result.source==='expired-conflict')return fail();
 return result;
}

function inspectCheckout(raw:unknown,expected:ApprovedCheckout,now:number,method?:'qrph'){
 const data=obj(obj(raw).data),a=obj(data.attributes);
 if(method==='qrph'&&!isQrPhOnly(a.payment_method_types))return fail();
 if(data.type!=='checkout_session'||data.id!==expected.checkoutId||a.livemode!==true||
 a.reference_number!=='tw-'+expected.invoiceId||(a.status!=='active'&&a.status!=='expired')||
 !Array.isArray(a.line_items)||a.line_items.length!==1||!Array.isArray(a.payments)||a.payments.length>100||
 (a.pass_on_fees!==undefined&&a.pass_on_fees!==false))return fail();
 const line=obj(a.line_items[0]);
 if(line.amount!==expected.payableMinor||line.currency!=='PHP'||line.quantity!==1)return fail();
 const seen=new Set<string>();
 const payments:ReadbackEvidence[]=[];
 let uncertain=false;
 for(const entry of a.payments){
  const p=obj(entry),attrs=obj(p.attributes);
  if(p.type!=='payment'||typeof p.id!=='string'||!paymentId.test(p.id)||seen.has(p.id)||
  attrs.livemode!==undefined&&attrs.livemode!==true)return fail();
  seen.add(p.id);
  if(attrs.status==='failed')continue;
  if(attrs.status!=='paid'){uncertain=true;continue;}
  if(method==='qrph'&&!isQrPhSource(attrs.source))return fail();
  if(payments.length||attrs.amount!==expected.payableMinor||attrs.currency!=='PHP'||
  (attrs.refunded!==undefined&&attrs.refunded!==false)||attrs.disputed!==false||!Array.isArray(attrs.refunds)||attrs.refunds.length!==0||
  !positive(attrs.paid_at)||!positive(now))return fail();
  const paidMs=attrs.paid_at*1000;
  if(!Number.isSafeInteger(paidMs)||paidMs<expected.createdAt||paidMs>now)return fail();
  payments.push(Object.freeze({invoiceId:expected.invoiceId,merchantReference:expected.merchantReference,
  checkoutId:expected.checkoutId,paymentId:p.id,paidMinor:expected.payableMinor,currency:'PHP',
  paidAt:new Date(paidMs).toISOString(),source:'provider-readback'}));
 }
 // Do not infer settlement from intent status, redirect or an uncertain
 // concurrent attempt. A paid record on an expired session is inconsistent.
 const [evidence]=payments;
 if(evidence&&uncertain)return fail();
 if(evidence&&a.status==='expired')return {...evidence,source:'expired-conflict' as const};
 if(evidence)return evidence;
 if(uncertain)return 'waiting';
 if(a.status==='expired')return 'expired';
 return seen.size?'retry':'resume';
}

export function createPaymentReconciliation(config:Config,ports:Ports,http:typeof fetch,clock=Date.now){
 if(!config||typeof config.merchantReference!=='string'||!merchant.test(config.merchantReference)||
 typeof config.secretKey!=='string'||!/^sk_live_[A-Za-z0-9_-]{8,256}$/.test(config.secretKey)||
 !ports||typeof ports.target!=='function'||typeof ports.settle!=='function'||typeof http!=='function'||typeof clock!=='function')return fail();
 const merchantRef=config.merchantReference,configKey=config.secretKey;
 const method=isQrPhOnly(config.paymentMethods)?'qrph':undefined;
 const {target,settle}=ports;
 return async(invoiceId:string,payerId:string,signal:AbortSignal)=>{
  try{
   if(!uuid.test(invoiceId)||!uuid.test(payerId)||signal.aborted)return fail();
   const expected=readTarget(await target(invoiceId,payerId,merchantRef),invoiceId,merchantRef);
   if(signal.aborted)return fail();
   const evidence=await readCheckoutEvidence(expected,configKey,http,signal,clock,method);
   if(typeof evidence==='string')return Object.freeze({invoiceId,status:'payment-unconfirmed' as const,next:evidence});
   if(signal.aborted)return fail();
   // A lost acknowledgement requires another independent read-back or
   // authoritative status lookup, never a second checkout or payment.
   if(await settle(payerId,evidence)!==invoiceId||signal.aborted)return fail();
   return Object.freeze({invoiceId,status:'fulfilled' as const});
  }catch{return fail();}
 };
}

async function retrieve(expected:ApprovedCheckout,key:string,http:typeof fetch,signal:AbortSignal){
   if(typeof key!=='string'||!/^sk_live_[A-Za-z0-9_-]{8,256}$/.test(key)||!checkoutId.test(expected.checkoutId))return fail();
   const authorization='Basic '+btoa(key+':');
   const raw=await machineJsonRequest(http,endpoint+encodeURIComponent(expected.checkoutId),
   {method:'GET',headers:{authorization,accept:'application/json'}},131072,
   AbortSignal.any([signal,AbortSignal.timeout(15000)]));
   if(signal.aborted)return fail();
   return raw;
}

export async function readCheckoutEvidence(expected:ApprovedCheckout,key:string,http:typeof fetch,signal:AbortSignal,clock=Date.now,method?:'qrph'){
 const raw=await retrieve(expected,key,http,signal);
 return project(raw,expected,clock(),method);
}

// Never return a settlement credential for a retired order. Even conflicting
// paid details on an expired session can be matched for a review hold only.
export async function readArchivedConflict(expected:ApprovedCheckout,key:string,http:typeof fetch,signal:AbortSignal,clock=Date.now){
 const result=inspectCheckout(await retrieve(expected,key,http,signal),expected,clock(),'qrph');
 if(typeof result==='string')return fail();
 return {...result,source:'archive-review' as const};
}

// A separate, fresh authenticated lookup for a reviewed release. A failed
// attempt still needs to be consistent with this QR Ph order. A code timeout
// or any open payment intent is insufficient to retire a checkout.
export async function requireUnpaidExpiry(expected:ApprovedCheckout,key:string,http:typeof fetch,signal:AbortSignal,clock=Date.now){
 const raw=await retrieve(expected,key,http,signal);
 if(project(raw,expected,clock(),'qrph')!=='expired')return fail();
 const a=obj(obj(obj(raw).data).attributes);
 function failed(payment:unknown){
  const entry=obj(payment),attrs=obj(entry.attributes);
  if(entry.type!=='payment'||typeof entry.id!=='string'||!paymentId.test(entry.id)||
    attrs.status!=='failed'||attrs.livemode!==true||attrs.currency!=='PHP'||
    attrs.amount!==expected.payableMinor||!isQrPhSource(attrs.source)||attrs.paid_at!=null||
    attrs.disputed!==false||!Array.isArray(attrs.refunds)||attrs.refunds.length||
    (attrs.refunded!==undefined&&attrs.refunded!==false))return fail();
  return entry.id;
 }
 const failures=new Set((a.payments as unknown[]).map(failed));
 if(a.payment_intent!=null){
  const intent=obj(a.payment_intent),attrs=obj(intent.attributes);
  if(intent.type!=='payment_intent'||attrs.status!=='cancelled'||attrs.livemode!==true||
    attrs.amount!==expected.payableMinor||attrs.currency!=='PHP'||!Array.isArray(attrs.payments)||
    attrs.payments.length>failures.size)return fail();
  for(const attempt of attrs.payments)if(!failures.delete(failed(attempt)))return fail();
 }
}
