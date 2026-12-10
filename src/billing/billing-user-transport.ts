// Inactive request-owned billing transport. No route registration or generic
// signing interface. Caller must supply canonical verifiedTransferActor.
import {machineJsonRequest} from '../storage/machine-json-response.ts';
import {createPaymentReconciliation,type ReadbackEvidence} from './payment-reconciliation.ts';
import {createCheckoutCreation} from './checkout-creation.ts';

const fail=():never=>{throw Error('BILLING_UNAVAILABLE');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const merchant=/^[A-Za-z0-9._:-]{1,160}$/;
const endpoints=Object.freeze({'status':'tw_billing_status_v1','reconcile-open':'tw_billing_reconcile_open_v1','reconcile-settle':'tw_billing_reconcile_settle_v1','checkout-claim':'tw_billing_checkout_claim_v1','checkout-observe':'tw_billing_checkout_observe_v1','checkout-resume':'tw_billing_checkout_resume_v1','checkout-finish':'tw_billing_checkout_finish_v1'} as const);
type Operation=keyof typeof endpoints;
type Actor=Readonly<{principalId:string;sessionId:string}>;
type Config=Readonly<{url:string;publishableKey:string;proofKey:Uint8Array;merchantReference:string;providerKey:string;paymentMethods?:Parameters<typeof createCheckoutCreation>[0]['paymentMethods']}>;
type Verify=(token:string)=>Promise<Actor>;
const states=['invoice-issued','checkout-review-required','payment-unconfirmed','fulfilled'] as const;
function object(v:unknown):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 return v as Record<string,unknown>;
}
export function createBillingUserTransport(config:Config,verify:Verify,rpcHttp:typeof fetch,providerHttp:typeof fetch){
 if(!config||!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(config.url)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(config.publishableKey)||
 !(config.proofKey instanceof Uint8Array)||config.proofKey.length!==32||config.proofKey.every(v=>v===0)||
 !merchant.test(config.merchantReference)||!/^sk_live_[A-Za-z0-9_-]{8,256}$/.test(config.providerKey)||
 typeof verify!=='function'||typeof rpcHttp!=='function'||typeof providerHttp!=='function')return fail();
 const {url,publishableKey:apikey,merchantReference:merchantRef,providerKey}=config;
 const selected=config.paymentMethods===undefined?undefined:Object.freeze([...config.paymentMethods]);
 const enc=new TextEncoder(),copy=new Uint8Array(config.proofKey);
 const key=crypto.subtle.importKey('raw',copy,{name:'HMAC',hash:'SHA-256'},false,['sign']).finally(()=>copy.fill(0));
 async function request(token:string,invoiceId:string,signal:AbortSignal,action:'status'|'reconcile'|'checkout-create'|'checkout-resume'){
  if(typeof token!=='string'||token.length>8192||!/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token)||
  typeof invoiceId!=='string'||!uuid.test(invoiceId)||signal.aborted)return fail();
  const initial=await verify(token);
  if(!initial||!uuid.test(initial.principalId)||!uuid.test(initial.sessionId)||signal.aborted)return fail();
  const actor=Object.freeze({...initial});
  async function call(op:Operation,payload:Record<string,unknown>,callSignal=signal){
   if(callSignal.aborted)return fail();
   const envelope=JSON.stringify({version:1,actorId:actor.principalId,sessionId:actor.sessionId,operation:op,expiresAt:Math.floor(Date.now()/1000)+60,nonce:crypto.randomUUID(),payload});
   if(enc.encode(envelope).length>4096)return fail();
   const mac=await crypto.subtle.sign('HMAC',await key,enc.encode('talaworks-billing-proof-v1\n'+envelope));
   const signature=Array.from(new Uint8Array(mac),b=>b.toString(16).padStart(2,'0')).join('');
   if(callSignal.aborted)return fail();
   return machineJsonRequest(rpcHttp,url+'/rest/v1/rpc/'+endpoints[op],{method:'POST',headers:{apikey,authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify({p_envelope:envelope,p_signature:signature})},4096,AbortSignal.any([callSignal,AbortSignal.timeout(10000)]));
  }
  async function status(){
   const result=object(await call('status',{invoiceId}));
   if(result.invoiceId!==invoiceId||result.currency!=='PHP'||typeof result.payableMinor!=='number'||!Number.isSafeInteger(result.payableMinor)||result.payableMinor<1||
   typeof result.status!=='string'||!states.some(s=>s===result.status)||signal.aborted)return fail();
   return Object.freeze({invoiceId,payableMinor:result.payableMinor,currency:'PHP' as const,status:result.status});
  }
  async function revalidate(){
   const current=await verify(token);
   if(current?.principalId!==actor.principalId||current?.sessionId!==actor.sessionId||signal.aborted)return fail();
  }
  if(action==='checkout-create'||action==='checkout-resume'){
   if(!selected)return fail();
   let claimId:string|undefined;
   let observedId:string|undefined;
   const checkout=createCheckoutCreation({merchantReference:merchantRef,secretKey:providerKey,paymentMethods:selected},{
    claim:async(id,payer,ref)=>{
     if(id!==invoiceId||payer!==actor.principalId||ref!==merchantRef||claimId)return fail();
     const row=object(await call('checkout-claim',{invoiceId,merchantReference:merchantRef}));
     if(typeof row.claimId!=='string'||!uuid.test(row.claimId))return fail();
     claimId=row.claimId;
     return row;
    },
    observe:async(id,claim,ref,providerId)=>{
     if(id!==invoiceId||!claimId||claim!==claimId||ref!==merchantRef||observedId||typeof providerId!=='string'||!/^cs_[A-Za-z0-9_-]{1,150}$/.test(providerId))return fail();
     // A known provider ID should be recorded even after client cancellation.
     // Independent bounded record-only call; DB still requires original live
     // authenticated claim session and proof. No checkout URL is returned.
     const result=await call('checkout-observe',{invoiceId,claimId,merchantReference:merchantRef,checkoutId:providerId},AbortSignal.timeout(10000));
     if(result!==providerId)return fail();
     observedId=providerId;
     return result;
    },
    resume:async(id,payer,ref)=>{
     if(id!==invoiceId||payer!==actor.principalId||ref!==merchantRef||claimId)return fail();
     const row=object(await call('checkout-resume',{invoiceId,merchantReference:merchantRef}));
     if(typeof row.claimId!=='string'||!uuid.test(row.claimId)||typeof row.checkoutId!=='string'||!/^cs_[A-Za-z0-9_-]{1,150}$/.test(row.checkoutId))return fail();
     claimId=row.claimId;observedId=row.checkoutId;
     return row;
    },
    finish:async(id,claim,payer,ref,providerId)=>{
     if(id!==invoiceId||!claimId||claim!==claimId||payer!==actor.principalId||ref!==merchantRef||!observedId||providerId!==observedId||signal.aborted)return fail();
     await revalidate();
     return call('checkout-finish',{invoiceId,claimId,merchantReference:merchantRef,checkoutId:observedId});
    }
   },providerHttp);
   return action==='checkout-create'?checkout.create(invoiceId,actor.principalId,signal):checkout.resume(invoiceId,actor.principalId,signal);
  }
  const before=await status();
  if(action==='status'||before.status==='fulfilled')return before;
  if(before.status!=='payment-unconfirmed')return before;
  let attemptId:string|undefined;
  const reconcile=createPaymentReconciliation({merchantReference:merchantRef,secretKey:providerKey},{
   target:async(id,payer,ref)=>{
    if(id!==invoiceId||payer!==actor.principalId||ref!==merchantRef||attemptId)return fail();
    const row=object(await call('reconcile-open',{invoiceId,merchantReference:merchantRef}));
    if(typeof row.attemptId!=='string'||!uuid.test(row.attemptId))return fail();
    attemptId=row.attemptId;
    return row;
   },
   settle:async(payer:string,evidence:ReadbackEvidence)=>{
    if(!attemptId||payer!==actor.principalId||evidence.invoiceId!==invoiceId||evidence.merchantReference!==merchantRef||signal.aborted)return fail();
    // Reverify canonical session after provider I/O. SQL independently
    // verifies JWT/session existence, current owner and admission.
    await revalidate();
    return call('reconcile-settle',{...evidence,attemptId});
   }
  },providerHttp);
  await reconcile(invoiceId,actor.principalId,signal);
  return status();
 }
 const execute=async(token:string,invoiceId:string,signal:AbortSignal,action:'status'|'reconcile'|'checkout-create'|'checkout-resume')=>{
  try{return await request(token,invoiceId,signal,action);}catch{return fail();}
 };
 return Object.freeze({status:(token:string,invoiceId:string,signal:AbortSignal)=>execute(token,invoiceId,signal,'status'),
 reconcile:(token:string,invoiceId:string,signal:AbortSignal)=>execute(token,invoiceId,signal,'reconcile'),
 createCheckout:(token:string,invoiceId:string,signal:AbortSignal)=>execute(token,invoiceId,signal,'checkout-create'),
 resumeCheckout:(token:string,invoiceId:string,signal:AbortSignal)=>execute(token,invoiceId,signal,'checkout-resume')});
}
