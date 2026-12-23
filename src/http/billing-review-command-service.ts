// Unmounted original billing mutation boundary. Exact journal operations only;
// no unbound writer, payment, rotation, or entitlement authority.
import {parseBillingReviewCommand,type ReviewQuoteCommand,type ReviewInvoiceCommand,type BillingReviewCommand} from './billing-review-contract.ts';
import {createBillingReviewService,type BillingReviewActor} from './billing-review-service.ts';
export const BILLING_COMMAND_VERSION='2026.12-billing-command-v1' as const;
export const BILLING_COMMAND_PATH='/api/v1/billing/review/command';
export const BILLING_COMMAND_SERVING_REVIEWED=false as const;
const id=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const fail=():never=>{throw Error('BILLING_COMMAND_UNAVAILABLE');};
export type BillingQuoteOperation=Readonly<{kind:'reserve-quote'|'execute-quote';confirm:true;command:ReviewQuoteCommand}>;
export function parseBillingQuoteOperation(raw:unknown):BillingQuoteOperation{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.getPrototypeOf(raw)!==Object.prototype)throw new RangeError('Invalid billing command');
 const v=raw as Record<string,unknown>;
 if(Reflect.ownKeys(v).length!==3||!['kind','confirm','command'].every(k=>Object.hasOwn(v,k))||(v.kind!=='reserve-quote'&&v.kind!=='execute-quote')||v.confirm!==true)throw new RangeError('Invalid billing command');
 const command=parseBillingReviewCommand(v.command);
 if(command.kind!=='quote')throw new RangeError('Invalid billing command');
 return Object.freeze({kind:v.kind,confirm:true,command});
}
export type BillingQuoteCommandPort=Readonly<{
 // Both operations must independently enforce canonical session, payer, exact
 // contract/reservation and closed-cycle denial in the committed transaction.
 journalReserve(actor:BillingReviewActor,command:ReviewQuoteCommand,signal:AbortSignal):Promise<unknown>;
 journalQuote(actor:BillingReviewActor,command:ReviewQuoteCommand,signal:AbortSignal):Promise<unknown>;
}>;
function verified(v:BillingReviewActor):BillingReviewActor{
 if(!v||!id(v.principalId)||!id(v.sessionId))return fail();
 return Object.freeze({principalId:v.principalId,sessionId:v.sessionId});
}
function createCommandService<T extends BillingReviewCommand,K extends string>(parse:(raw:unknown)=>Readonly<{kind:K;command:T}>,isReservation:(kind:K)=>boolean,reserve:(actor:BillingReviewActor,command:T,signal:AbortSignal)=>Promise<unknown>,runCommitted:(actor:BillingReviewActor,command:BillingReviewCommand,signal:AbortSignal)=>Promise<unknown>,clock:()=>number){
 const execution=createBillingReviewService({runCommitted},clock);
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const operation=parse(raw),command=operation.command;
  signal.throwIfAborted();const actor=verified(await verify());signal.throwIfAborted();
  let payload:unknown;
  if(isReservation(operation.kind)){
   const status=await reserve(actor,command,signal);
   if(status!=='reserved'&&status!=='existing-reservation'&&status!=='blocked')return fail();
   payload=Object.freeze({status});
  }else{
   payload=await execution.execute(command,async()=>actor,signal);
  }
  signal.throwIfAborted();
  const after=verified(await verify());signal.throwIfAborted();
  if(after.principalId!==actor.principalId||after.sessionId!==actor.sessionId)return fail();
  return Object.freeze({version:BILLING_COMMAND_VERSION,kind:operation.kind,scope:Object.freeze({organizationId:command.organizationId,...actor}),command,payload});
 }});
}

export function createBillingQuoteCommandService(port:BillingQuoteCommandPort,clock:()=>number=Date.now){
 return createCommandService(parseBillingQuoteOperation,k=>k==='reserve-quote',(a,c,s)=>port.journalReserve(a,c,s),(a,c,s)=>c.kind==='quote'?port.journalQuote(a,c,s):fail(),clock);
}
export type BillingInvoiceOperation=Readonly<{kind:'reserve-invoice'|'execute-invoice';confirm:true;command:ReviewInvoiceCommand}>;
export function parseBillingInvoiceOperation(raw:unknown):BillingInvoiceOperation{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.getPrototypeOf(raw)!==Object.prototype)throw new RangeError('Invalid billing command');
 const v=raw as Record<string,unknown>;
 if(Reflect.ownKeys(v).length!==3||!['kind','confirm','command'].every(k=>Object.hasOwn(v,k))||(v.kind!=='reserve-invoice'&&v.kind!=='execute-invoice')||v.confirm!==true)throw new RangeError('Invalid billing command');
 const command=parseBillingReviewCommand(v.command);
 if(command.kind!=='confirm-invoice'||command.quoteId===command.requestId)throw new RangeError('Invalid billing command');
 return Object.freeze({kind:v.kind,confirm:true,command});
}
export type BillingInvoiceCommandPort=Readonly<{
 // Existing transactional journal wrappers verify payer/session, exact parent,
 // reservation, live quotation, staff scope and closed-cycle denial.
 invoiceReserve(actor:BillingReviewActor,command:ReviewInvoiceCommand,signal:AbortSignal):Promise<unknown>;
 journalInvoice(actor:BillingReviewActor,command:ReviewInvoiceCommand,signal:AbortSignal):Promise<unknown>;
}>;
export function createBillingInvoiceCommandService(port:BillingInvoiceCommandPort,clock:()=>number=Date.now){
 return createCommandService(parseBillingInvoiceOperation,k=>k==='reserve-invoice',(a,c,s)=>port.invoiceReserve(a,c,s),(a,c,s)=>c.kind==='confirm-invoice'?port.journalInvoice(a,c,s):fail(),clock);
}
export function parseOriginalBillingCommand(raw:unknown):BillingQuoteOperation|BillingInvoiceOperation{
 if(raw&&typeof raw==='object'&&'kind' in raw&&(raw.kind==='reserve-invoice'||raw.kind==='execute-invoice'))return parseBillingInvoiceOperation(raw);
 return parseBillingQuoteOperation(raw);
}
export function createOriginalBillingCommandService(port:BillingQuoteCommandPort&BillingInvoiceCommandPort,clock:()=>number=Date.now){
 const quote=createBillingQuoteCommandService(port,clock),invoice=createBillingInvoiceCommandService(port,clock);
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const operation=parseOriginalBillingCommand(raw);
  return operation.command.kind==='quote'?quote.run(raw,verify,signal):invoice.run(raw,verify,signal);
 }});
}

export type BillingClosureCommand=Readonly<{organizationId:string;accountId:string;quoteId:string;invoiceId:string}>;
export type BillingClosureOperation=Readonly<{kind:'close-original-cycle';confirm:true;command:BillingClosureCommand}>;
export function parseBillingClosureOperation(raw:unknown):BillingClosureOperation{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.getPrototypeOf(raw)!==Object.prototype)throw new RangeError('Invalid closure command');
 const v=raw as Record<string,unknown>;
 if(Reflect.ownKeys(v).length!==3||!['kind','confirm','command'].every(k=>Object.hasOwn(v,k))||v.kind!=='close-original-cycle'||v.confirm!==true||!v.command||typeof v.command!=='object'||Array.isArray(v.command)||Object.getPrototypeOf(v.command)!==Object.prototype)throw new RangeError('Invalid closure command');
 const c=v.command as Record<string,unknown>;
 if(Reflect.ownKeys(c).length!==4||!['organizationId','accountId','quoteId','invoiceId'].every(k=>Object.hasOwn(c,k))||!id(c.organizationId)||!id(c.accountId)||!id(c.quoteId)||!id(c.invoiceId)||c.quoteId===c.invoiceId)throw new RangeError('Invalid closure command');
 return Object.freeze({kind:v.kind,confirm:true,command:Object.freeze({organizationId:c.organizationId,accountId:c.accountId,quoteId:c.quoteId,invoiceId:c.invoiceId})});
}
export type BillingClosureCommandPort=Readonly<{
 // The committed transaction must independently check payer/session and exact
 // original committed parent records, serialize with mutations, and append
 // at most one immutable closure marker. No implicit successor.
 closeCycle(actor:BillingReviewActor,organizationId:string,accountId:string,quoteId:string,invoiceId:string,confirm:true,signal:AbortSignal):Promise<unknown>;
}>;
export function createBillingClosureCommandService(port:BillingClosureCommandPort){
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const operation=parseBillingClosureOperation(raw),c=operation.command;
  signal.throwIfAborted();const actor=verified(await verify());signal.throwIfAborted();
  const status=await port.closeCycle(actor,c.organizationId,c.accountId,c.quoteId,c.invoiceId,true,signal);
  if(status!=='closed'&&status!=='already-closed'&&status!=='blocked')return fail();
  signal.throwIfAborted();const after=verified(await verify());signal.throwIfAborted();
  if(after.principalId!==actor.principalId||after.sessionId!==actor.sessionId)return fail();
  // Acknowledgment is not the durable closure marker. Client must read history.
  return Object.freeze({version:BILLING_COMMAND_VERSION,kind:operation.kind,scope:Object.freeze({organizationId:c.organizationId,...actor}),command:c,payload:Object.freeze({status,payable:false as const})});
 }});
}
export function parseOriginalLifecycleCommand(raw:unknown):BillingQuoteOperation|BillingInvoiceOperation|BillingClosureOperation{
 if(raw&&typeof raw==='object'&&'kind' in raw&&raw.kind==='close-original-cycle')return parseBillingClosureOperation(raw);
 return parseOriginalBillingCommand(raw);
}
export function createOriginalLifecycleCommandService(port:BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort,clock:()=>number=Date.now){
 const original=createOriginalBillingCommandService(port,clock),closure=createBillingClosureCommandService(port);
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const operation=parseOriginalLifecycleCommand(raw);
  return operation.kind==='close-original-cycle'?closure.run(raw,verify,signal):original.run(raw,verify,signal);
 }});
}

export type SuccessorQuoteOperation=
 |Readonly<{kind:'reserve-successor-quote';confirm:true;cycleId:string;priorQuoteId:string;priorInvoiceId:string;command:ReviewQuoteCommand}>
 |Readonly<{kind:'execute-successor-quote';confirm:true;cycleId:string;command:ReviewQuoteCommand}>;
export function parseSuccessorQuoteOperation(raw:unknown):SuccessorQuoteOperation{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.getPrototypeOf(raw)!==Object.prototype)throw new RangeError('Invalid successor command');
 const v=raw as Record<string,unknown>;
 const keys=v.kind==='reserve-successor-quote'?['kind','confirm','cycleId','priorQuoteId','priorInvoiceId','command']:['kind','confirm','cycleId','command'];
 if(Reflect.ownKeys(v).length!==keys.length||!keys.every(k=>Object.hasOwn(v,k))||v.confirm!==true||!id(v.cycleId)||(v.kind!=='reserve-successor-quote'&&v.kind!=='execute-successor-quote'))throw new RangeError('Invalid successor command');
 const command=parseBillingReviewCommand(v.command);
 if(command.kind!=='quote'||command.requestId===v.cycleId)throw new RangeError('Invalid successor quotation');
 if(v.kind==='reserve-successor-quote'){
  if(!id(v.priorQuoteId)||!id(v.priorInvoiceId)||new Set([v.cycleId,v.priorQuoteId,v.priorInvoiceId,command.requestId]).size!==4)throw new RangeError('Invalid predecessor');
  return Object.freeze({kind:v.kind,confirm:true,cycleId:v.cycleId,priorQuoteId:v.priorQuoteId,priorInvoiceId:v.priorInvoiceId,command});
 }
 return Object.freeze({kind:v.kind,confirm:true,cycleId:v.cycleId,command});
}
export type BillingSuccessorQuotePort=Readonly<{
 successorReserve(actor:BillingReviewActor,cycleId:string,priorQuoteId:string,priorInvoiceId:string,command:ReviewQuoteCommand,confirm:true,signal:AbortSignal):Promise<unknown>;
 successorQuote(actor:BillingReviewActor,cycleId:string,command:ReviewQuoteCommand,signal:AbortSignal):Promise<unknown>;
}>;
export function createSuccessorQuoteCommandService(port:BillingSuccessorQuotePort,clock:()=>number=Date.now){
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const op=parseSuccessorQuoteOperation(raw),command=op.command;
  signal.throwIfAborted();const actor=verified(await verify());signal.throwIfAborted();
  let payload:unknown;
  if(op.kind==='reserve-successor-quote'){
   const status=await port.successorReserve(actor,op.cycleId,op.priorQuoteId,op.priorInvoiceId,command,true,signal);
   if(status!=='reserved'&&status!=='existing-reservation'&&status!=='blocked')return fail();
   payload=Object.freeze({status});
  }else{
   const execution=createBillingReviewService({runCommitted:(a,c,s)=>c.kind==='quote'?port.successorQuote(a,op.cycleId,c,s):fail()},clock);
   payload=await execution.execute(command,async()=>actor,signal);
  }
  signal.throwIfAborted();const after=verified(await verify());signal.throwIfAborted();
  if(after.principalId!==actor.principalId||after.sessionId!==actor.sessionId)return fail();
  return Object.freeze({version:BILLING_COMMAND_VERSION,kind:op.kind,scope:Object.freeze({organizationId:command.organizationId,...actor}),cycleId:op.cycleId,...(op.kind==='reserve-successor-quote'?{priorQuoteId:op.priorQuoteId,priorInvoiceId:op.priorInvoiceId}:{}),command,payload});
 }});
}
export function parseBillingLifecycleCommand(raw:unknown){
 if(raw&&typeof raw==='object'&&'kind' in raw&&(raw.kind==='reserve-successor-quote'||raw.kind==='execute-successor-quote'))return parseSuccessorQuoteOperation(raw);
 return parseOriginalLifecycleCommand(raw);
}
export function createBillingLifecycleCommandService(port:BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort&BillingSuccessorQuotePort,clock:()=>number=Date.now){
 const original=createOriginalLifecycleCommandService(port,clock),successor=createSuccessorQuoteCommandService(port,clock);
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const op=parseBillingLifecycleCommand(raw);
  return op.kind==='reserve-successor-quote'||op.kind==='execute-successor-quote'?successor.run(raw,verify,signal):original.run(raw,verify,signal);
 }});
}

export type SuccessorInvoiceOperation=Readonly<{kind:'reserve-successor-invoice'|'execute-successor-invoice';confirm:true;cycleId:string;command:ReviewInvoiceCommand}>;
export function parseSuccessorInvoiceOperation(raw:unknown):SuccessorInvoiceOperation{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.getPrototypeOf(raw)!==Object.prototype)throw new RangeError('Invalid successor invoice command');
 const v=raw as Record<string,unknown>;
 if(Reflect.ownKeys(v).length!==4||!['kind','confirm','cycleId','command'].every(k=>Object.hasOwn(v,k))||v.confirm!==true||!id(v.cycleId)||(v.kind!=='reserve-successor-invoice'&&v.kind!=='execute-successor-invoice'))throw new RangeError('Invalid successor invoice command');
 const command=parseBillingReviewCommand(v.command);
 if(command.kind!=='confirm-invoice'||new Set([v.cycleId,command.quoteId,command.requestId]).size!==3)throw new RangeError('Invalid successor invoice identity');
 return Object.freeze({kind:v.kind,confirm:true,cycleId:v.cycleId,command});
}
export type BillingSuccessorInvoicePort=Readonly<{
 successorInvoiceReserve(actor:BillingReviewActor,cycleId:string,command:ReviewInvoiceCommand,signal:AbortSignal):Promise<unknown>;
 successorInvoice(actor:BillingReviewActor,cycleId:string,command:ReviewInvoiceCommand,signal:AbortSignal):Promise<unknown>;
}>;
export function createSuccessorInvoiceCommandService(port:BillingSuccessorInvoicePort,clock:()=>number=Date.now){
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const op=parseSuccessorInvoiceOperation(raw),command=op.command;
  signal.throwIfAborted();const actor=verified(await verify());signal.throwIfAborted();
  let payload:unknown;
  if(op.kind==='reserve-successor-invoice'){
   const status=await port.successorInvoiceReserve(actor,op.cycleId,command,signal);
   if(status!=='reserved'&&status!=='existing-reservation'&&status!=='blocked')return fail();
   payload=Object.freeze({status});
  }else{
   const execution=createBillingReviewService({runCommitted:(a,c,s)=>c.kind==='confirm-invoice'?port.successorInvoice(a,op.cycleId,c,s):fail()},clock);
   payload=await execution.execute(command,async()=>actor,signal);
  }
  signal.throwIfAborted();const after=verified(await verify());signal.throwIfAborted();
  if(after.principalId!==actor.principalId||after.sessionId!==actor.sessionId)return fail();
  return Object.freeze({version:BILLING_COMMAND_VERSION,kind:op.kind,scope:Object.freeze({organizationId:command.organizationId,...actor}),cycleId:op.cycleId,command,payload});
 }});
}
export function parseBillingInvoiceLifecycleCommand(raw:unknown){
 if(raw&&typeof raw==='object'&&'kind' in raw&&(raw.kind==='reserve-successor-invoice'||raw.kind==='execute-successor-invoice'))return parseSuccessorInvoiceOperation(raw);
 return parseBillingLifecycleCommand(raw);
}
export function createBillingInvoiceLifecycleCommandService(port:BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort&BillingSuccessorQuotePort&BillingSuccessorInvoicePort,clock:()=>number=Date.now){
 const lifecycle=createBillingLifecycleCommandService(port,clock),invoice=createSuccessorInvoiceCommandService(port,clock);
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const op=parseBillingInvoiceLifecycleCommand(raw);
  return op.kind==='reserve-successor-invoice'||op.kind==='execute-successor-invoice'?invoice.run(raw,verify,signal):lifecycle.run(raw,verify,signal);
 }});
}

export type SuccessorClosureOperation=Readonly<{kind:'close-successor-cycle';confirm:true;cycleId:string;command:BillingClosureCommand}>;
export function parseSuccessorClosureOperation(raw:unknown):SuccessorClosureOperation{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.getPrototypeOf(raw)!==Object.prototype)throw new RangeError('Invalid successor closure');
 const v=raw as Record<string,unknown>;
 if(Reflect.ownKeys(v).length!==4||!['kind','confirm','cycleId','command'].every(k=>Object.hasOwn(v,k))||v.kind!=='close-successor-cycle'||v.confirm!==true||!id(v.cycleId))throw new RangeError('Invalid successor closure');
 const {command}=parseBillingClosureOperation({kind:'close-original-cycle',confirm:true,command:v.command});
 if(new Set([v.cycleId,command.quoteId,command.invoiceId]).size!==3)throw new RangeError('Invalid successor closure identity');
 return Object.freeze({kind:v.kind,confirm:true,cycleId:v.cycleId,command});
}
export type BillingSuccessorClosurePort=Readonly<{
 successorClose(actor:BillingReviewActor,organizationId:string,accountId:string,cycleId:string,quoteId:string,invoiceId:string,confirm:true,signal:AbortSignal):Promise<unknown>;
}>;
export function createSuccessorClosureCommandService(port:BillingSuccessorClosurePort){
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const op=parseSuccessorClosureOperation(raw),c=op.command;
  signal.throwIfAborted();const actor=verified(await verify());signal.throwIfAborted();
  const status=await port.successorClose(actor,c.organizationId,c.accountId,op.cycleId,c.quoteId,c.invoiceId,true,signal);
  if(status!=='closed'&&status!=='already-closed'&&status!=='blocked')return fail();
  signal.throwIfAborted();const after=verified(await verify());signal.throwIfAborted();
  if(after.principalId!==actor.principalId||after.sessionId!==actor.sessionId)return fail();
  return Object.freeze({version:BILLING_COMMAND_VERSION,kind:op.kind,scope:Object.freeze({organizationId:c.organizationId,...actor}),cycleId:op.cycleId,command:c,payload:Object.freeze({status,payable:false as const})});
 }});
}
export function parseCompleteBillingLifecycleCommand(raw:unknown){
 if(raw&&typeof raw==='object'&&'kind' in raw&&raw.kind==='close-successor-cycle')return parseSuccessorClosureOperation(raw);
 return parseBillingInvoiceLifecycleCommand(raw);
}
export function createCompleteBillingLifecycleCommandService(port:BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort&BillingSuccessorQuotePort&BillingSuccessorInvoicePort&BillingSuccessorClosurePort,clock:()=>number=Date.now){
 const lifecycle=createBillingInvoiceLifecycleCommandService(port,clock),closure=createSuccessorClosureCommandService(port);
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const op=parseCompleteBillingLifecycleCommand(raw);
  return op.kind==='close-successor-cycle'?closure.run(raw,verify,signal):lifecycle.run(raw,verify,signal);
 }});
}
