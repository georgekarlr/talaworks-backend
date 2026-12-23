// Inert hosted transaction contract: no network client, SQL, credentials,
// elevated fixture adapter, or production registration. The injected executor
// must independently authenticate the session and enforce payer/contract,
// exact journal identity and serializable commit/snapshot semantics.
import {parseBillingReadRequest,createBillingReadService,type BillingReadRequest,type BillingReadPort} from './billing-review-read-service.ts';
import {parseCompleteBillingLifecycleCommand,type BillingQuoteCommandPort,type BillingInvoiceCommandPort,type BillingClosureCommandPort,type BillingSuccessorQuotePort,type BillingSuccessorInvoicePort,type BillingSuccessorClosurePort} from './billing-review-command-service.ts';
import {projectBillingReviewQuote,type BillingReviewActor} from './billing-review-service.ts';
import {projectBillingReviewReceipt} from './billing-review-contract.ts';
export const HOSTED_BILLING_TRANSACTION_VERSION='2026.12-hosted-billing-transaction-v1' as const;
export const HOSTED_BILLING_TRANSACTION_REVIEWED=false as const;
type Command=ReturnType<typeof parseCompleteBillingLifecycleCommand>;
type Operation=Readonly<{kind:'read';request:BillingReadRequest}>|Readonly<{kind:'command';operation:Command}>;
export type HostedBillingTransactionRequest=Readonly<{version:typeof HOSTED_BILLING_TRANSACTION_VERSION;actor:BillingReviewActor;operation:Operation}>;
export type HostedBillingTransactionExecutor=Readonly<{
 // One call, one authenticated authorized snapshot or committed operation.
 // Never retry an uncertain mutation; the read journal resolves its outcome.
 invoke(request:HostedBillingTransactionRequest,signal:AbortSignal):Promise<unknown>;
}>;
type Port=BillingReadPort&BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort&BillingSuccessorQuotePort&BillingSuccessorInvoicePort&BillingSuccessorClosurePort;
const fail=():never=>{throw Error('HOSTED_BILLING_TRANSACTION_UNAVAILABLE');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
function exact(raw:unknown,keys:readonly string[]):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Object.getPrototypeOf(raw)!==Object.prototype||Reflect.ownKeys(raw).length!==keys.length||!keys.every(k=>Object.hasOwn(raw,k)))return fail();
 return raw as Record<string,unknown>;
}
function actor(raw:unknown):BillingReviewActor{
 const v=exact(raw,['principalId','sessionId']);
 if(!id(v.principalId)||!id(v.sessionId))return fail();
 return Object.freeze({principalId:v.principalId,sessionId:v.sessionId});
}
function operation(raw:unknown):Operation{
 if(!raw||typeof raw!=='object'||!('kind' in raw))return fail();
 if(raw.kind==='read'){const v=exact(raw,['kind','request']);return Object.freeze({kind:'read',request:parseBillingReadRequest(v.request)});}
 if(raw.kind==='command'){const v=exact(raw,['kind','operation']);return Object.freeze({kind:'command',operation:parseCompleteBillingLifecycleCommand(v.operation)});}
 return fail();
}
function equal(a:unknown,b:unknown){return JSON.stringify(a)===JSON.stringify(b);}
export function parseHostedBillingTransactionRequest(raw:unknown):HostedBillingTransactionRequest{
 const v=exact(raw,['version','actor','operation']);
 if(v.version!==HOSTED_BILLING_TRANSACTION_VERSION)return fail();
 return Object.freeze({version:HOSTED_BILLING_TRANSACTION_VERSION,actor:actor(v.actor),operation:operation(v.operation)});
}
export function createHostedBillingTransactionPort(config:Readonly<{executor:HostedBillingTransactionExecutor;transactionReviewed?:boolean;clock?:()=>number}>):Port{
 if(typeof config.executor?.invoke!=='function')return fail();
 const enabled=config.transactionReviewed===true,clock=config.clock??Date.now;
 async function invoke(who:BillingReviewActor,raw:Operation,signal:AbortSignal){
  if(!enabled)return fail();
  signal.throwIfAborted();
  const pinned=actor(who),op=operation(raw);
  const request=parseHostedBillingTransactionRequest({version:HOSTED_BILLING_TRANSACTION_VERSION,actor:pinned,operation:op});
  // No fallback, retry or client-controlled transport selection.
  const reply=await config.executor.invoke(request,signal);
  signal.throwIfAborted();
  const v=exact(reply,['version','actor','operation','result']);
  if(v.version!==HOSTED_BILLING_TRANSACTION_VERSION||!equal(actor(v.actor),pinned)||!equal(operation(v.operation),op))return fail();
  return v.result;
 }
 async function command(who:BillingReviewActor,raw:unknown,signal:AbortSignal){
  const op=parseCompleteBillingLifecycleCommand(raw);
  const result=await invoke(who,{kind:'command',operation:op},signal);
  if(op.kind==='close-original-cycle'||op.kind==='close-successor-cycle'){
   if(result!=='closed'&&result!=='already-closed'&&result!=='blocked')return fail();
  }else if(op.kind==='reserve-quote'||op.kind==='reserve-invoice'||op.kind==='reserve-successor-quote'||op.kind==='reserve-successor-invoice'){
   if(result!=='reserved'&&result!=='existing-reservation'&&result!=='blocked')return fail();
  }else if(op.command.kind==='quote'){
   projectBillingReviewQuote(op.command,result,clock());
  }else{
   const v=exact(result,['draftId']);
   if(v.draftId===op.command.quoteId||v.draftId===op.command.requestId)return fail();
   projectBillingReviewReceipt(op.command,v.draftId);
  }
  signal.throwIfAborted();return result;
 }
 return Object.freeze({
  async read(who,q,signal){
   const request=parseBillingReadRequest(q),pinned=actor(who);
   const result=await invoke(pinned,{kind:'read',request},signal);
   // Use the canonical read projector before releasing the port result.
   const reader=createBillingReadService({read:async()=>result});
   const projected=await reader.read(request,async()=>pinned,signal);
   return request.kind==='discover'?projected.payload.references:projected.payload;
  },
  journalReserve:(a,c,s)=>command(a,{kind:'reserve-quote',confirm:true,command:c},s),
  journalQuote:(a,c,s)=>command(a,{kind:'execute-quote',confirm:true,command:c},s),
  invoiceReserve:(a,c,s)=>command(a,{kind:'reserve-invoice',confirm:true,command:c},s),
  journalInvoice:(a,c,s)=>command(a,{kind:'execute-invoice',confirm:true,command:c},s),
  closeCycle:(a,organizationId,accountId,quoteId,invoiceId,confirm,s)=>command(a,{kind:'close-original-cycle',confirm,command:{organizationId,accountId,quoteId,invoiceId}},s),
  successorReserve:(a,cycleId,priorQuoteId,priorInvoiceId,c,confirm,s)=>command(a,{kind:'reserve-successor-quote',confirm,cycleId,priorQuoteId,priorInvoiceId,command:c},s),
  successorQuote:(a,cycleId,c,s)=>command(a,{kind:'execute-successor-quote',confirm:true,cycleId,command:c},s),
  successorInvoiceReserve:(a,cycleId,c,s)=>command(a,{kind:'reserve-successor-invoice',confirm:true,cycleId,command:c},s),
  successorInvoice:(a,cycleId,c,s)=>command(a,{kind:'execute-successor-invoice',confirm:true,cycleId,command:c},s),
  successorClose:(a,organizationId,accountId,cycleId,quoteId,invoiceId,confirm,s)=>command(a,{kind:'close-successor-cycle',confirm,cycleId,command:{organizationId,accountId,quoteId,invoiceId}},s)
 });
}
