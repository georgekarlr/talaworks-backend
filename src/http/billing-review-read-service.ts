// Unmounted read-only billing boundary. No connection, credentials, writes or payment.
import {parseBillingReviewCommand} from './billing-review-contract.ts';
import type {BillingReviewActor} from './billing-review-service.ts';
export const BILLING_READ_VERSION='2026.12-billing-read-v1' as const;
export const BILLING_READ_PATH='/api/v1/billing/review/read';
export const BILLING_READ_SERVING_REVIEWED=false as const;
const id=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const fail=():never=>{throw Error('BILLING_READ_UNAVAILABLE');};
function shape(raw:unknown,keys:readonly string[]):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.getPrototypeOf(raw)!==Object.prototype||Reflect.ownKeys(raw).length!==keys.length||!keys.every(k=>Object.hasOwn(raw,k)))return fail();
 return raw as Record<string,unknown>;
}
export type BillingReadRequest=Readonly<{kind:'discover';organizationId:string}>|Readonly<{kind:'completed-history';organizationId:string;accountId:string;contractId:string;cycleId:string|null}>|Readonly<{kind:'journal-history';organizationId:string;accountId:string;contractId:string}>|Readonly<{kind:'cycle-history';organizationId:string;accountId:string;contractId:string}>;
export function parseBillingReadRequest(raw:unknown):BillingReadRequest{
 if(!raw||typeof raw!=='object')throw new RangeError('Invalid billing read request');
 const kind=(raw as Record<string,unknown>).kind;
 try{
  const v=shape(raw,kind==='discover'?['kind','organizationId']:(kind==='journal-history'||kind==='cycle-history')?['kind','organizationId','accountId','contractId']:['kind','organizationId','accountId','contractId','cycleId']);
  if(!id(v.organizationId))return fail();
  if(kind==='discover')return Object.freeze({kind,organizationId:v.organizationId});
  if(kind==='cycle-history'&&id(v.accountId)&&id(v.contractId))return Object.freeze({kind,organizationId:v.organizationId,accountId:v.accountId,contractId:v.contractId});
  if(kind==='journal-history'&&id(v.accountId)&&id(v.contractId))return Object.freeze({kind,organizationId:v.organizationId,accountId:v.accountId,contractId:v.contractId});
  if(kind==='completed-history'&&id(v.accountId)&&id(v.contractId)&&(v.cycleId===null||id(v.cycleId)))return Object.freeze({kind,organizationId:v.organizationId,accountId:v.accountId,contractId:v.contractId,cycleId:v.cycleId});
 }catch{throw new RangeError('Invalid billing read request');}
 throw new RangeError('Invalid billing read request');
}
export type BillingReadPort=Readonly<{
 // One authorized serializable snapshot. Recheck canonical actor/payer and
 // exact selected contract within the transaction before reading history.
 read(actor:BillingReviewActor,request:BillingReadRequest,signal:AbortSignal):Promise<unknown>;
}>;
function references(raw:unknown){
 if(!Array.isArray(raw)||raw.length>100)return fail();
 const seen=new Set<string>();
 return Object.freeze(raw.map(x=>{
  const v=shape(x,['accountId','contractId','pricingVersion']);
  if(!id(v.accountId)||!id(v.contractId)||v.pricingVersion!=='2026.12-standard-v1'||seen.has(v.contractId))return fail();
  seen.add(v.contractId);return Object.freeze({accountId:v.accountId,contractId:v.contractId,pricingVersion:v.pricingVersion});
 }));
}
type HistoryRequest=Extract<BillingReadRequest,{kind:'completed-history'}>;
function journal(raw:unknown,q:HistoryRequest,kind:'quote'|'confirm-invoice'){
 const v=shape(raw,['command','outcome']),command=parseBillingReviewCommand(v.command);
 if(command.kind!==kind||command.organizationId!==q.organizationId||command.accountId!==q.accountId||(command.kind==='quote'&&command.contractId!==q.contractId))return fail();
 const o=shape(v.outcome,['kind','organizationId','accountId','requestId','status','draftId','payable']);
 if(o.kind!==kind||o.organizationId!==q.organizationId||o.accountId!==q.accountId||o.requestId!==command.requestId||o.status!=='committed-review-draft'||!id(o.draftId)||o.payable!==false)return fail();
 return Object.freeze({command,outcome:Object.freeze({kind,organizationId:q.organizationId,accountId:q.accountId,requestId:command.requestId,status:'committed-review-draft' as const,draftId:o.draftId,payable:false as const})});
}
function invoice(raw:unknown,q:HistoryRequest,parent:ReturnType<typeof journal>){
 const v=shape(raw,['contractId','command','outcome']),i=journal({command:v.command,outcome:v.outcome},q,'confirm-invoice');
 if(v.contractId!==q.contractId||i.command.kind!=='confirm-invoice'||i.command.quoteId!==parent.outcome.draftId)return fail();
 return Object.freeze({...i,contractId:q.contractId});
}
function closure(raw:unknown,q:HistoryRequest,parent:ReturnType<typeof journal>,i:ReturnType<typeof invoice>){
 const v=shape(raw,['status','organizationId','accountId','quoteId','invoiceId','payable']);
 if(v.status!=='closed'||v.organizationId!==q.organizationId||v.accountId!==q.accountId||v.quoteId!==parent.outcome.draftId||v.invoiceId!==i.outcome.draftId||v.payable!==false)return fail();
 return Object.freeze({status:'closed' as const,organizationId:q.organizationId,accountId:q.accountId,quoteId:parent.outcome.draftId,invoiceId:i.outcome.draftId,payable:false as const});
}
export function projectCompletedBillingHistory(raw:unknown,q:HistoryRequest){
 const v=shape(raw,['references','quote','invoice','closure','successor']);
 const refs=references(v.references);
 if(!refs.some(r=>r.accountId===q.accountId&&r.contractId===q.contractId))return fail();
 const quote=journal(v.quote,q,'quote'),inv=invoice(v.invoice,q,quote),closed=closure(v.closure,q,quote,inv);
 const requests=new Set([quote.command.requestId,inv.command.requestId]),drafts=new Set([closed.quoteId,closed.invoiceId]);
 if(Number(requests.size)!==2||Number(drafts.size)!==2)return fail();
 if(q.cycleId===null){if(v.successor!==null)return fail();return Object.freeze({references:refs,quote,invoice:inv,closure:closed,successor:null});}
 const s=shape(v.successor,['quote','invoice','closure']);
 const sq=shape(s.quote,['cycleId','priorQuoteId','priorInvoiceId','command','outcome']);
 const si=shape(s.invoice,['cycleId','priorQuoteId','priorInvoiceId','contractId','command','outcome']);
 const sc=shape(s.closure,['status','organizationId','accountId','cycleId','priorQuoteId','priorInvoiceId','quoteId','invoiceId','payable']);
 for(const x of [sq,si,sc])if(x.cycleId!==q.cycleId||x.priorQuoteId!==closed.quoteId||x.priorInvoiceId!==closed.invoiceId)return fail();
 const next=journal({command:sq.command,outcome:sq.outcome},q,'quote');
 const ni=invoice({contractId:si.contractId,command:si.command,outcome:si.outcome},q,next);
 const nc=closure({status:sc.status,organizationId:sc.organizationId,accountId:sc.accountId,quoteId:sc.quoteId,invoiceId:sc.invoiceId,payable:sc.payable},q,next,ni);
 requests.add(next.command.requestId);requests.add(ni.command.requestId);drafts.add(nc.quoteId);drafts.add(nc.invoiceId);
 if(requests.size!==4||drafts.size!==4)return fail();
 const link=Object.freeze({cycleId:q.cycleId,priorQuoteId:closed.quoteId,priorInvoiceId:closed.invoiceId});
 return Object.freeze({references:refs,quote,invoice:inv,closure:closed,successor:Object.freeze({quote:Object.freeze({...next,...link}),invoice:Object.freeze({...ni,...link}),closure:Object.freeze({...nc,...link})})});
}
type JournalRequest=Extract<BillingReadRequest,{kind:'journal-history'}>;
function pendingJournal(raw:unknown,q:JournalRequest,kind:'quote'|'confirm-invoice'){
 const v=shape(raw,['command','outcome']),command=parseBillingReviewCommand(v.command);
 if(command.kind!==kind||command.organizationId!==q.organizationId||command.accountId!==q.accountId||(command.kind==='quote'&&command.contractId!==q.contractId))return fail();
 const o=shape(v.outcome,['kind','organizationId','accountId','requestId','status','draftId','payable']);
 if(o.kind!==kind||o.organizationId!==q.organizationId||o.accountId!==q.accountId||o.requestId!==command.requestId||o.payable!==false)return fail();
 if(o.status==='not-observed'&&o.draftId===null)return Object.freeze({command,outcome:Object.freeze({kind,organizationId:q.organizationId,accountId:q.accountId,requestId:command.requestId,status:'not-observed' as const,draftId:null,payable:false as const})});
 if(o.status==='committed-review-draft'&&id(o.draftId))return Object.freeze({command,outcome:Object.freeze({kind,organizationId:q.organizationId,accountId:q.accountId,requestId:command.requestId,status:'committed-review-draft' as const,draftId:o.draftId,payable:false as const})});
 return fail();
}
// Original cycle only. An empty or unresolved journal is historical observation,
// not permission to reserve, submit, rotate or fabricate a fresh quote.
export function projectOriginalBillingJournal(raw:unknown,q:JournalRequest){
 const v=shape(raw,['references','quote','invoice','closure']);
 const refs=references(v.references);
 if(!refs.some(r=>r.accountId===q.accountId&&r.contractId===q.contractId))return fail();
 const quote=v.quote===null?null:pendingJournal(v.quote,q,'quote');
 let inv:null|Readonly<ReturnType<typeof pendingJournal>&{contractId:string}>=null;
 if(v.invoice!==null){
  if(!quote||quote.outcome.status!=='committed-review-draft')return fail();
  const i=shape(v.invoice,['command','outcome','contractId']);
  const entry=pendingJournal({command:i.command,outcome:i.outcome},q,'confirm-invoice');
  if(i.contractId!==q.contractId||entry.command.kind!=='confirm-invoice'||entry.command.quoteId!==quote.outcome.draftId||entry.command.requestId===quote.command.requestId||entry.outcome.draftId===quote.outcome.draftId)return fail();
  inv=Object.freeze({...entry,contractId:q.contractId});
 }
 if(v.closure!==null){
  // Reuse the completed boundary instead of duplicating closure validation.
  const complete=projectCompletedBillingHistory({...v,successor:null},{...q,kind:'completed-history',cycleId:null});
  return Object.freeze({references:refs,quote:complete.quote,invoice:complete.invoice,closure:complete.closure});
 }
 return Object.freeze({references:refs,quote,invoice:inv,closure:null});
}
type CycleRequest=Extract<BillingReadRequest,{kind:'cycle-history'}>;
export function projectBillingCycleHistory(raw:unknown,q:CycleRequest){
 const v=shape(raw,['references','quote','invoice','closure','successor']);
 const original=projectOriginalBillingJournal({references:v.references,quote:v.quote,invoice:v.invoice,closure:v.closure},{...q,kind:'journal-history'});
 if(v.successor===null)return Object.freeze({...original,successor:null});
 if(!original.closure||!original.quote||!original.invoice)return fail();
 const s=shape(v.successor,['quote','invoice','closure']);
 const sq=shape(s.quote,['cycleId','priorQuoteId','priorInvoiceId','command','outcome']);
 if(!id(sq.cycleId)||sq.priorQuoteId!==original.closure.quoteId||sq.priorInvoiceId!==original.closure.invoiceId)return fail();
 const link=Object.freeze({cycleId:sq.cycleId,priorQuoteId:original.closure.quoteId,priorInvoiceId:original.closure.invoiceId});
 const match=(x:Record<string,unknown>)=>x.cycleId===link.cycleId&&x.priorQuoteId===link.priorQuoteId&&x.priorInvoiceId===link.priorInvoiceId;
 const strip=({command,outcome}:Record<string,unknown>)=>({command,outcome});
 const si=s.invoice===null?null:shape(s.invoice,['cycleId','priorQuoteId','priorInvoiceId','command','outcome','contractId']);
 const sc=s.closure===null?null:shape(s.closure,['status','organizationId','accountId','cycleId','priorQuoteId','priorInvoiceId','quoteId','invoiceId','payable']);
 if(si&&!match(si)||sc&&!match(sc))return fail();
 const next=projectOriginalBillingJournal({references:v.references,quote:strip(sq),invoice:si?{...strip(si),contractId:si.contractId}:null,closure:sc?{status:sc.status,organizationId:sc.organizationId,accountId:sc.accountId,quoteId:sc.quoteId,invoiceId:sc.invoiceId,payable:sc.payable}:null},{...q,kind:'journal-history'});
 if(!next.quote)return fail();
 const req=[original.quote.command.requestId,original.invoice.command.requestId,next.quote.command.requestId,...(next.invoice?[next.invoice.command.requestId]:[])];
 const drafts=[original.closure.quoteId,original.closure.invoiceId,next.quote.outcome.draftId,next.invoice?.outcome.draftId].filter(Boolean);
 if(new Set(req).size!==req.length||new Set(drafts).size!==drafts.length)return fail();
 return Object.freeze({...original,successor:Object.freeze({quote:Object.freeze({...next.quote,...link}),invoice:next.invoice?Object.freeze({...next.invoice,...link}):null,closure:next.closure?Object.freeze({...next.closure,...link}):null})});
}
function verified(raw:BillingReviewActor):BillingReviewActor{
 if(!raw||!id(raw.principalId)||!id(raw.sessionId))return fail();
 return Object.freeze({principalId:raw.principalId,sessionId:raw.sessionId});
}
export function createBillingReadService(port:BillingReadPort){
 return Object.freeze({async read(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const request=parseBillingReadRequest(raw);
  signal.throwIfAborted();
  const actor=verified(await verify());signal.throwIfAborted();
  const result=await port.read(actor,request,signal);signal.throwIfAborted();
  const payload=request.kind==='discover'?Object.freeze({references:references(result)}):request.kind==='journal-history'?projectOriginalBillingJournal(result,request):request.kind==='cycle-history'?projectBillingCycleHistory(result,request):projectCompletedBillingHistory(result,request);
  const after=verified(await verify());signal.throwIfAborted();
  if(after.principalId!==actor.principalId||after.sessionId!==actor.sessionId)return fail();
  return Object.freeze({version:BILLING_READ_VERSION,kind:request.kind,scope:Object.freeze({organizationId:request.organizationId,...actor}),payload});
 }});
}
