// Inactive server-only checkout creation candidate.
// No route, merchant configuration, database grants or provider call on import.
// A durable administrator-owned claim must commit before the one POST.
import {storageOrder} from './storage-order.ts';
import {isQrPhOnly} from './qrph.ts';
import {machineJsonRequest} from '../storage/machine-json-response.ts';

const fail=():never=>{throw Error('CHECKOUT_CREATION_UNCONFIRMED');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const merchant=/^[A-Za-z0-9._:-]{1,160}$/;
const checkoutId=/^cs_[A-Za-z0-9_-]{1,150}$/;
const methods=['qrph','gcash','card','paymaya'] as const;
type Method=typeof methods[number];
const returnUrl='https://talaworks.ceintelly.com/app/settings?tab=billing';
const endpoint='https://api.paymongo.com/v2/checkout_sessions';
const retrieveEndpoint='https://api.paymongo.com/v1/checkout_sessions/';

type Claim=Readonly<{label:string;invoiceId:string;claimId:string;merchantReference:string;payableMinor:number;currency:'PHP'}>;
type Created=Readonly<{checkoutId:string;checkoutUrl:string}>;
type Ports=Readonly<{
 // Each port must resolve only after its respective DB transaction commits.
 // claim checks active payer and uses the immutable approved invoice amount.
 claim:(invoiceId:string,payerId:string,merchantReference:string)=>Promise<unknown>;
 observe:(invoiceId:string,claimId:string,merchantReference:string,checkoutId:string)=>Promise<unknown>;
 resume:(invoiceId:string,payerId:string,merchantReference:string)=>Promise<unknown>;
 finish:(invoiceId:string,claimId:string,payerId:string,merchantReference:string,checkoutId:string)=>Promise<unknown>;
}>;
type Config=Readonly<{merchantReference:string;secretKey:string;paymentMethods:readonly Method[]}>;
function obj(value:unknown):Record<string,unknown>{
 if(!value||typeof value!=='object'||Array.isArray(value))return fail();
 return value as Record<string,unknown>;
}
function readClaim(value:unknown,invoiceId:string,merchantReference:string):Claim{
 const v=obj(value);
 if(v.invoiceId!==invoiceId||v.merchantReference!==merchantReference||typeof v.claimId!=='string'||!uuid.test(v.claimId)||
 typeof v.payableMinor!=='number'||!Number.isSafeInteger(v.payableMinor)||v.payableMinor<1||v.currency!=='PHP')return fail();
 let label='TalaWorks Organization subscription';
 if(v.storageKind!==undefined||v.storageUnits!==undefined){
  const item=storageOrder({kind:v.storageKind,units:v.storageUnits,extensionId:null});
  if(!item)return fail();
  label='TalaWorks · '+item.units+(item.kind==='files'?' TB file storage':' GB database storage')+' · 12 months';
 }
 return Object.freeze({label,invoiceId,claimId:v.claimId,merchantReference,payableMinor:v.payableMinor,currency:'PHP'});
}
function readIdentity(value:unknown):string{
 const data=obj(obj(value).data),a=obj(data.attributes);
 if(data.type!=='checkout_session'||typeof data.id!=='string'||!checkoutId.test(data.id)||a.livemode!==true)return fail();
 return data.id;
}
function readCheckout(value:unknown,claim:Claim,expectedId:string,qrPhOnly:boolean):Created{
 const data=obj(obj(value).data),a=obj(data.attributes);
 if(qrPhOnly&&!isQrPhOnly(a.payment_method_types))return fail();
 if(readIdentity(value)!==expectedId||data.id!==expectedId||
 a.status!=='active'||a.reference_number!=='tw-'+claim.invoiceId||
 !Array.isArray(a.line_items)||a.line_items.length!==1)return fail();
 // Missing/ambiguous payments are not proof of a resumable checkout.
 if(!Array.isArray(a.payments)||a.payments.length>100)return fail();
 for(const entry of a.payments){
  const payment=obj(entry),attributes=obj(payment.attributes);
  if(payment.type!=='payment'||typeof payment.id!=='string'||!/^pay_[A-Za-z0-9_-]{1,150}$/.test(payment.id)||attributes.status!=='failed')return fail();
 }
 const item=obj(a.line_items[0]);
 if(item.amount!==claim.payableMinor||item.currency!=='PHP'||item.quantity!==1||(a.pass_on_fees!==undefined&&a.pass_on_fees!==false))return fail();
 if(typeof a.checkout_url!=='string'||a.checkout_url.length>4096||/[\s\x00-\x1f\x7f]/.test(a.checkout_url))return fail();
 const url=new URL(a.checkout_url);
 if(url.origin!=='https://checkout.paymongo.com'||url.username||url.password||url.pathname==='/'||url.href!==a.checkout_url)return fail();
 return Object.freeze({checkoutId:expectedId,checkoutUrl:a.checkout_url});
}

// Validate a single immutable snapshot before any claim, even when the caller
// still holds references to the original configuration or method list.
export function checkedCheckoutConfig(config:Config):Config{
 const {merchantReference,secretKey,paymentMethods}=config;
 if(typeof merchantReference!=='string'||!merchant.test(merchantReference)||
 typeof secretKey!=='string'||!/^sk_live_[A-Za-z0-9_-]{8,256}$/.test(secretKey)||
 merchantReference===secretKey||!Array.isArray(paymentMethods)||
 paymentMethods.length<1||paymentMethods.length>methods.length)return fail();
 const selected=Object.freeze([...paymentMethods]);
 if(new Set(selected).size!==selected.length||selected.some(m=>!methods.includes(m)))return fail();
 return Object.freeze({merchantReference,secretKey,paymentMethods:selected});
}

// No automatic retries. Errors after the durable claim require reconciliation.
function createPaymongoCheckoutAdapter(config:Config,http:typeof fetch){
 const selected=config.paymentMethods,merchantRef=config.merchantReference;
 const authorization='Basic '+btoa(config.secretKey+':');
 const create=async(claim:Claim,signal:AbortSignal):Promise<string>=>{
  if(signal.aborted||claim.merchantReference!==merchantRef)return fail();
  const body={data:{attributes:{
   line_items:[{name:claim.label,amount:claim.payableMinor,currency:'PHP',quantity:1}],
   payment_method_types:selected,success_url:returnUrl,cancel_url:returnUrl,
   reference_number:'tw-'+claim.invoiceId,pass_on_fees:false,send_email_receipt:false
  }}};
  const result=await machineJsonRequest(http,endpoint,{method:'POST',headers:{authorization,'content-type':'application/json'},body:JSON.stringify(body)},131072,AbortSignal.any([signal,AbortSignal.timeout(15000)]));
  // Once a valid response is available, let the caller preserve its ID
  // even if cancellation occurs before the observation is committed.
  return readIdentity(result);
 };
 const retrieve=async(claim:Claim,id:string,signal:AbortSignal):Promise<Created>=>{
  if(signal.aborted||claim.merchantReference!==merchantRef||!checkoutId.test(id))return fail();
  const result=await machineJsonRequest(http,retrieveEndpoint+encodeURIComponent(id),{method:'GET',headers:{authorization,'accept':'application/json'}},131072,AbortSignal.any([signal,AbortSignal.timeout(15000)]));
  if(signal.aborted)return fail();
  return readCheckout(result,claim,id,isQrPhOnly(selected));
 };
 return Object.freeze({create,retrieve});
}

// payerId is a verified live user identity supplied by a future trusted
// authorization boundary, never a value selected by a browser. No transport
// to the admin-only SQL is supplied here, and no provider URL is stored.
export function createCheckoutCreation(config:Config,ports:Ports,http:typeof fetch){
 if(!config||typeof http!=='function'||!ports||typeof ports.claim!=='function'||typeof ports.observe!=='function'||typeof ports.resume!=='function'||typeof ports.finish!=='function')return fail();
 const checked=checkedCheckoutConfig(config);
 const adapter=createPaymongoCheckoutAdapter(checked,http),merchantRef=checked.merchantReference;
 const {claim:reserve,observe,resume,finish}=ports;
 const complete=async(claim:Claim,id:string,payerId:string,signal:AbortSignal)=>{
  const result=await adapter.retrieve(claim,id,signal);
  if(signal.aborted)return fail();
  const bound=await finish(claim.invoiceId,claim.claimId,payerId,merchantRef,id);
  if(bound!==claim.invoiceId||signal.aborted)return fail();
  return Object.freeze({invoiceId:claim.invoiceId,checkoutUrl:result.checkoutUrl,status:'checkout-created' as const});
 };
 const create=async(invoiceId:string,payerId:string,signal:AbortSignal)=>{
  try{
   if(!uuid.test(invoiceId)||!uuid.test(payerId)||signal.aborted)return fail();
   const claim=readClaim(await reserve(invoiceId,payerId,merchantRef),invoiceId,merchantRef);
   if(signal.aborted)return fail();
   const id=await adapter.create(claim,signal);
   // Persist the known ID even if the request is cancelled after provider creation.
   if(await observe(invoiceId,claim.claimId,merchantRef,id)!==id||signal.aborted)return fail();
   return await complete(claim,id,payerId,signal);
  }catch{return fail();}
 };
 const resumeExisting=async(invoiceId:string,payerId:string,signal:AbortSignal)=>{
  try{
   if(!uuid.test(invoiceId)||!uuid.test(payerId)||signal.aborted)return fail();
   const stored=obj(await resume(invoiceId,payerId,merchantRef));
   const claim=readClaim(stored,invoiceId,merchantRef);
   if(typeof stored.checkoutId!=='string'||!checkoutId.test(stored.checkoutId)||signal.aborted)return fail();
   return await complete(claim,stored.checkoutId,payerId,signal);
  }catch{return fail();}
 };
 return Object.freeze({create,resume:resumeExisting});
}
