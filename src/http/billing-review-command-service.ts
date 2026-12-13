// Unmounted original-quote mutation boundary. Only exact journal operations;
// no unbound writer, invoice, payment, rotation, or entitlement authority.
import {parseBillingReviewCommand,type ReviewQuoteCommand} from './billing-review-contract.ts';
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
export function createBillingQuoteCommandService(port:BillingQuoteCommandPort,clock:()=>number=Date.now){
 const execution=createBillingReviewService({runCommitted:(actor,command,signal)=>{
  if(command.kind!=='quote')return fail();
  return port.journalQuote(actor,command,signal);
 }},clock);
 return Object.freeze({async run(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal){
  const operation=parseBillingQuoteOperation(raw),command=operation.command;
  signal.throwIfAborted();const actor=verified(await verify());signal.throwIfAborted();
  let payload:unknown;
  if(operation.kind==='reserve-quote'){
   const status=await port.journalReserve(actor,command,signal);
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
