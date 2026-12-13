// Disposable fixture protocol only. No pg import, pool factory, DSN, credentials,
// runtime registration or application grants. The native fixture rolls back
// the NOLOGIN role and its schema; a real transport cannot use this adapter.
import type {BillingReadPort} from './billing-review-read-service.ts';
import type {BillingReviewActor,BillingReviewTransactionPort} from './billing-review-service.ts';
import {projectBillingReviewQuote} from './billing-review-service.ts';
import {parseBillingReviewCommand,projectBillingReviewReceipt,type BillingReviewCommand} from './billing-review-contract.ts';
export type FixtureQueryResult={rows:readonly Record<string,unknown>[]};
export interface BillingFixtureConnection{
 query(statement:string,parameters?:readonly unknown[]):Promise<FixtureQueryResult>;
 release(destroy:true):void;
}
export interface BillingFixtureConnections{connect():Promise<BillingFixtureConnection>;}
export type BillingFixtureFailure='unavailable'|'denied'|'conflict'|'unknown-outcome';
export class BillingFixtureError extends Error{
 readonly kind:BillingFixtureFailure;
 constructor(kind:BillingFixtureFailure){super('BILLING_REVIEW_'+kind.toUpperCase());this.kind=kind;}
}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const id=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
const unavailable=():never=>{throw new BillingFixtureError('unavailable');};
const obj=(v:unknown):v is Record<string,unknown>=>v!==null&&typeof v==='object'&&!Array.isArray(v)&&Object.getPrototypeOf(v)===Object.prototype;
const exact=(v:Record<string,unknown>,keys:readonly string[])=>Reflect.ownKeys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
function oneValue(r:FixtureQueryResult):unknown{
 if(!Array.isArray(r.rows)||r.rows.length!==1||!obj(r.rows[0])||!exact(r.rows[0],['value']))return unavailable();
 return r.rows[0].value;
}
function preCommitFailure(error:unknown):BillingFixtureError{
 if(error instanceof BillingFixtureError)return error;
 const code=error&&typeof error==='object'&&'code' in error?error.code:undefined;
 return new BillingFixtureError(code==='42501'?'denied':code==='40001'||code==='23505'?'conflict':'unavailable');
}
const GUARD="SELECT (session_user='supabase_admin' AND current_user='supabase_admin' AND current_database()='postgres' AND current_setting('tw_review.disposable',true)='d3-fixture-v1' AND current_setting('listen_addresses')='' AND inet_server_addr() IS NULL AND current_setting('server_version_num')::integer BETWEEN 170000 AND 179999 AND current_setting('data_directory') ~ '^/tmp/tw-d3-review-[A-Za-z0-9_]+/data$' AND EXISTS(SELECT 1 FROM pg_roles WHERE rolname='tw_billing_review_fixture' AND NOT (rolcanlogin OR rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls OR rolinherit)) AND to_regnamespace('tw_billing_review_fixture_api') IS NOT NULL) AS value";
const ROLE="SET LOCAL ROLE tw_billing_review_fixture";
const BIND="SELECT set_config('request.jwt.claims',$1,true),set_config('request.jwt.claim',$1,true),set_config('request.jwt.claim.sub',$2,true)";
const QUOTE="SELECT tw_billing_review_fixture_api.quote($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::integer,$6::integer,$7::text) AS value";
const INVOICE="SELECT tw_billing_review_fixture_api.invoice($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::boolean) AS value";
const RECONCILE="SELECT tw_billing_review_fixture_api.reconcile($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::integer,$7::integer,$8::text,$9::uuid) AS value";
const SUCCESSOR_RESERVE="SELECT tw_billing_review_fixture_api.successor_reserve($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::integer,$9::integer,$10::text,$11::boolean) AS value";
const SUCCESSOR_QUOTE="SELECT tw_billing_review_fixture_api.successor_quote($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::integer,$7::integer,$8::text) AS value";
const SUCCESSOR_DISCOVER="SELECT tw_billing_review_fixture_api.successor_discover($1::uuid,$2::uuid,$3::uuid) AS value";
const SUCCESSOR_LOAD="SELECT tw_billing_review_fixture_api.successor_load($1::uuid,$2::uuid,$3::uuid) AS value";
const SUCCESSOR_INVOICE_RESERVE="SELECT tw_billing_review_fixture_api.successor_invoice_reserve($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::boolean) AS value";
const SUCCESSOR_INVOICE_LOAD="SELECT tw_billing_review_fixture_api.successor_invoice_load($1::uuid,$2::uuid,$3::uuid) AS value";
const SUCCESSOR_INVOICE="SELECT tw_billing_review_fixture_api.successor_invoice($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::boolean) AS value";
const SUCCESSOR_CLOSE="SELECT tw_billing_review_fixture_api.successor_close($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::boolean) AS value";
const SUCCESSOR_CLOSURE_LOAD="SELECT tw_billing_review_fixture_api.successor_closure_load($1::uuid,$2::uuid,$3::uuid) AS value";
const CLOSE_CYCLE="SELECT tw_billing_review_fixture_api.close_cycle($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::boolean) AS value";
const CYCLE_LOAD="SELECT tw_billing_review_fixture_api.cycle_load($1::uuid,$2::uuid) AS value";
const INVOICE_RESERVE="SELECT tw_billing_review_fixture_api.invoice_reserve($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::boolean) AS value";
const INVOICE_LOAD="SELECT tw_billing_review_fixture_api.invoice_load($1::uuid,$2::uuid) AS value";
const JOURNAL_INVOICE="SELECT tw_billing_review_fixture_api.journal_invoice($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::boolean) AS value";
const JOURNAL_QUOTE="SELECT tw_billing_review_fixture_api.journal_quote($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::integer,$6::integer,$7::text) AS value";
const JOURNAL_RESERVE="SELECT tw_billing_review_fixture_api.journal_reserve($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::integer,$7::integer,$8::text,$9::uuid) AS value";
const JOURNAL_LOAD="SELECT tw_billing_review_fixture_api.journal_load($1::uuid,$2::uuid) AS value";
const ACCOUNTS="SELECT tw_billing_review_fixture_api.accounts($1::uuid) AS value";

async function fixtureTransaction<T>(connections:BillingFixtureConnections,actor:BillingReviewActor,signal:AbortSignal,work:(c:BillingFixtureConnection)=>Promise<T>):Promise<T>{
 if(!actor||!id(actor.principalId)||!id(actor.sessionId))return unavailable();
 const verified=Object.freeze({principalId:actor.principalId,sessionId:actor.sessionId});
 signal.throwIfAborted();
 const c=await connections.connect();
 let began=false,commitAttempted=false,committed=false;
 try{
  signal.throwIfAborted();
  if(oneValue(await c.query(GUARD))!==true)return unavailable();
  signal.throwIfAborted();
  // Mark attempted BEGIN before awaiting, so any uncertain BEGIN is cleaned up.
  began=true;
  await c.query('BEGIN ISOLATION LEVEL SERIALIZABLE');
  await c.query("SET LOCAL statement_timeout = '10s'");
  await c.query("SET LOCAL lock_timeout = '5s'");
  await c.query("SET LOCAL idle_in_transaction_session_timeout = '15s'");
  await c.query(ROLE);
  await c.query(BIND,[JSON.stringify({sub:verified.principalId,session_id:verified.sessionId,role:'authenticated',is_anonymous:false}),verified.principalId]);
  signal.throwIfAborted();
  const value=await work(c);
  signal.throwIfAborted();
  commitAttempted=true;
  await c.query('COMMIT');
  committed=true;
  return value;
 }catch(error){
  if(began&&!committed){try{await c.query('ROLLBACK');}catch{throw new BillingFixtureError('unknown-outcome');}}
  // A lost COMMIT response never authorizes retry or success.
  if(commitAttempted)throw new BillingFixtureError('unknown-outcome');
  throw preCommitFailure(error);
 }finally{
  // Even success discards the isolated connection; never reuse local claims.
  try{c.release(true);}catch{throw new BillingFixtureError(committed||commitAttempted?'unknown-outcome':'unavailable');}
 }
}
export type BillingFixtureAccount=Readonly<{accountId:string;contractId:string;pricingVersion:'2026.12-standard-v1'}>;
export function parseFixtureAccountDiscovery(raw:unknown):readonly BillingFixtureAccount[]{
 if(!Array.isArray(raw)||raw.length>100)return unavailable();
 const seen=new Set<string>();
 const result=raw.map(v=>{
  if(!obj(v)||!exact(v,['accountId','contractId','pricingVersion'])||!id(v.accountId)||!id(v.contractId)||v.pricingVersion!=='2026.12-standard-v1'||seen.has(v.contractId))return unavailable();
  seen.add(v.contractId);
  return Object.freeze({accountId:v.accountId,contractId:v.contractId,pricingVersion:v.pricingVersion});
 });
 return Object.freeze(result);
}
export type BillingFixtureOutcome=Readonly<{kind:BillingReviewCommand['kind'];organizationId:string;accountId:string;requestId:string;status:'not-observed'|'committed-review-draft';draftId:string|null;payable:false}>;
export function parseFixtureOutcome(raw:unknown,command:BillingReviewCommand):BillingFixtureOutcome{
 if(!obj(raw)||!exact(raw,['kind','organizationId','accountId','requestId','status','draftId','payable'])||raw.kind!==command.kind||raw.organizationId!==command.organizationId||raw.accountId!==command.accountId||raw.requestId!==command.requestId||raw.payable!==false)return unavailable();
 if(raw.status==='not-observed'&&raw.draftId===null)return Object.freeze({kind:command.kind,organizationId:command.organizationId,accountId:command.accountId,requestId:command.requestId,status:raw.status,draftId:null,payable:false});
 if(raw.status==='committed-review-draft'&&id(raw.draftId))return Object.freeze({kind:command.kind,organizationId:command.organizationId,accountId:command.accountId,requestId:command.requestId,status:raw.status,draftId:raw.draftId,payable:false});
 return unavailable();
}
export type BillingFixtureReservation='reserved'|'existing-reservation'|'blocked';
export type BillingFixtureJournalEntry=Readonly<{command:Readonly<BillingReviewCommand>;outcome:BillingFixtureOutcome}>;
export type FixtureSuccessor=Readonly<BillingFixtureJournalEntry&{cycleId:string;priorQuoteId:string;priorInvoiceId:string}>;
export function parseFixtureSuccessor(raw:unknown,org:string,account:string,cycleId:string):FixtureSuccessor{
 if(!id(cycleId)||!obj(raw)||!exact(raw,['cycleId','priorQuoteId','priorInvoiceId','command','outcome'])||raw.cycleId!==cycleId||!id(raw.priorQuoteId)||!id(raw.priorInvoiceId))return unavailable();
 const entry=parseFixtureJournalEntry({command:raw.command,outcome:raw.outcome},org,account);
 if(!entry||entry.command.kind!=='quote'||entry.outcome.draftId===raw.priorQuoteId||entry.outcome.draftId===raw.priorInvoiceId)return unavailable();
 return Object.freeze({...entry,cycleId,priorQuoteId:raw.priorQuoteId,priorInvoiceId:raw.priorInvoiceId});
}
export type FixtureClosedCycle=Readonly<{status:'closed';organizationId:string;accountId:string;quoteId:string;invoiceId:string;payable:false}>;
export type FixtureClosureStatus='closed'|'already-closed'|'blocked';
function parseClosureStatus(raw:unknown):FixtureClosureStatus{
 if(!obj(raw)||!exact(raw,['status'])||(raw.status!=='closed'&&raw.status!=='already-closed'&&raw.status!=='blocked'))return unavailable();
 return raw.status;
}
export function parseFixtureClosedCycle(raw:unknown,org:string,account:string):FixtureClosedCycle|null{
 if(!id(org)||!id(account))return unavailable();
 if(raw===null)return null;
 if(!obj(raw)||!exact(raw,['status','organizationId','accountId','quoteId','invoiceId','payable'])||raw.status!=='closed'||raw.organizationId!==org||raw.accountId!==account||!id(raw.quoteId)||!id(raw.invoiceId)||raw.payable!==false)return unavailable();
 return Object.freeze({status:'closed',organizationId:org,accountId:account,quoteId:raw.quoteId,invoiceId:raw.invoiceId,payable:false});
}
export type BillingFixtureInvoiceJournal=Readonly<BillingFixtureJournalEntry&{contractId:string}>;
export function parseFixtureInvoiceJournal(raw:unknown,organizationId:string,accountId:string):BillingFixtureInvoiceJournal|null{
 if(!id(organizationId)||!id(accountId))return unavailable();
 if(raw===null)return null;
 if(!obj(raw)||!exact(raw,['command','outcome','contractId'])||!id(raw.contractId))return unavailable();
 const entry=parseFixtureJournalEntry({command:raw.command,outcome:raw.outcome},organizationId,accountId);
 if(!entry||entry.command.kind!=='confirm-invoice')return unavailable();
 return Object.freeze({...entry,contractId:raw.contractId});
}
export type FixtureSuccessorInvoice=Readonly<BillingFixtureInvoiceJournal&{cycleId:string;priorQuoteId:string;priorInvoiceId:string}>;
export function parseFixtureSuccessorInvoice(raw:unknown,org:string,account:string,cycleId:string,parent:FixtureSuccessor):FixtureSuccessorInvoice|null{
 if(!id(cycleId)||parent.cycleId!==cycleId||parent.command.kind!=='quote'||parent.command.organizationId!==org||parent.command.accountId!==account||parent.outcome.status!=='committed-review-draft'||!id(parent.outcome.draftId))return unavailable();
 if(raw===null)return null;
 if(!obj(raw)||!exact(raw,['cycleId','priorQuoteId','priorInvoiceId','contractId','command','outcome'])||raw.cycleId!==cycleId||raw.priorQuoteId!==parent.priorQuoteId||raw.priorInvoiceId!==parent.priorInvoiceId)return unavailable();
 const invoice=parseFixtureInvoiceJournal({contractId:raw.contractId,command:raw.command,outcome:raw.outcome},org,account);
 if(!invoice||invoice.command.kind!=='confirm-invoice'||invoice.contractId!==parent.command.contractId||invoice.command.quoteId!==parent.outcome.draftId||invoice.command.requestId===parent.command.requestId||[parent.priorQuoteId,parent.priorInvoiceId,parent.outcome.draftId].includes(invoice.outcome.draftId??''))return unavailable();
 return Object.freeze({...invoice,cycleId,priorQuoteId:parent.priorQuoteId,priorInvoiceId:parent.priorInvoiceId});
}
export type FixtureSuccessorClosure=Readonly<FixtureClosedCycle&{cycleId:string;priorQuoteId:string;priorInvoiceId:string}>;
export function parseFixtureSuccessorClosure(raw:unknown,org:string,account:string,cycleId:string,parent:FixtureSuccessor,invoice:FixtureSuccessorInvoice|null):FixtureSuccessorClosure|null{
 if(!id(cycleId)||parent.cycleId!==cycleId||parent.command.organizationId!==org||parent.command.accountId!==account)return unavailable();
 if(raw===null)return null;
 if(!invoice||parent.outcome.status!=='committed-review-draft'||invoice.outcome.status!=='committed-review-draft'||invoice.cycleId!==cycleId||invoice.command.kind!=='confirm-invoice'||invoice.command.quoteId!==parent.outcome.draftId||!obj(raw)||!exact(raw,['status','organizationId','accountId','cycleId','priorQuoteId','priorInvoiceId','quoteId','invoiceId','payable'])||raw.cycleId!==cycleId||raw.priorQuoteId!==parent.priorQuoteId||raw.priorInvoiceId!==parent.priorInvoiceId||raw.quoteId!==parent.outcome.draftId||raw.invoiceId!==invoice.outcome.draftId)return unavailable();
 const closed=parseFixtureClosedCycle({status:raw.status,organizationId:raw.organizationId,accountId:raw.accountId,quoteId:raw.quoteId,invoiceId:raw.invoiceId,payable:raw.payable},org,account);
 if(!closed)return unavailable();
 return Object.freeze({...closed,cycleId,priorQuoteId:parent.priorQuoteId,priorInvoiceId:parent.priorInvoiceId});
}
function commandArgs(command:BillingReviewCommand):readonly unknown[]{
 return command.kind==='quote'?[command.organizationId,command.accountId,command.requestId,command.kind,command.contractId,command.additionalDatabaseGb,command.managedStorageTb,command.interval,null]:[command.organizationId,command.accountId,command.requestId,command.kind,null,null,null,null,command.quoteId];
}
export function parseFixtureReservation(raw:unknown):BillingFixtureReservation{
 if(!obj(raw)||!exact(raw,['status'])||(raw.status!=='reserved'&&raw.status!=='existing-reservation'&&raw.status!=='blocked'))return unavailable();
 return raw.status;
}
export function parseFixtureJournalEntry(raw:unknown,organizationId:string,accountId:string):BillingFixtureJournalEntry|null{
 if(!id(organizationId)||!id(accountId))return unavailable();
 if(raw===null)return null;
 if(!obj(raw)||!exact(raw,['command','outcome']))return unavailable();
 const command=parseBillingReviewCommand(raw.command);
 if(command.organizationId!==organizationId||command.accountId!==accountId)return unavailable();
 return Object.freeze({command:Object.freeze(command),outcome:parseFixtureOutcome(raw.outcome,command)});
}
export function createBillingFixtureAdapter(connections:BillingFixtureConnections,clock:()=>number=Date.now):BillingReviewTransactionPort&BillingReadPort&{discover(actor:BillingReviewActor,organizationId:string,signal:AbortSignal):Promise<readonly BillingFixtureAccount[]>;reconcile(actor:BillingReviewActor,command:BillingReviewCommand,signal:AbortSignal):Promise<BillingFixtureOutcome>;journalReserve(actor:BillingReviewActor,command:BillingReviewCommand,signal:AbortSignal):Promise<BillingFixtureReservation>;journalLoad(actor:BillingReviewActor,organizationId:string,accountId:string,signal:AbortSignal):Promise<BillingFixtureJournalEntry|null>;journalQuote(actor:BillingReviewActor,command:BillingReviewCommand,signal:AbortSignal):Promise<unknown>;invoiceReserve(actor:BillingReviewActor,command:BillingReviewCommand,signal:AbortSignal):Promise<BillingFixtureReservation>;invoiceLoad(actor:BillingReviewActor,organizationId:string,accountId:string,signal:AbortSignal):Promise<BillingFixtureInvoiceJournal|null>;journalInvoice(actor:BillingReviewActor,command:BillingReviewCommand,signal:AbortSignal):Promise<unknown>;closeCycle(actor:BillingReviewActor,organizationId:string,accountId:string,quoteId:string,invoiceId:string,confirm:true,signal:AbortSignal):Promise<FixtureClosureStatus>;cycleLoad(actor:BillingReviewActor,organizationId:string,accountId:string,signal:AbortSignal):Promise<FixtureClosedCycle|null>;successorReserve(actor:BillingReviewActor,cycleId:string,priorQuoteId:string,priorInvoiceId:string,command:BillingReviewCommand,confirm:true,signal:AbortSignal):Promise<BillingFixtureReservation>;successorQuote(actor:BillingReviewActor,cycleId:string,command:BillingReviewCommand,signal:AbortSignal):Promise<unknown>;successorLoad(actor:BillingReviewActor,organizationId:string,accountId:string,cycleId:string,signal:AbortSignal):Promise<FixtureSuccessor>;successorInvoiceReserve(actor:BillingReviewActor,cycleId:string,command:BillingReviewCommand,signal:AbortSignal):Promise<BillingFixtureReservation>;successorInvoice(actor:BillingReviewActor,cycleId:string,command:BillingReviewCommand,signal:AbortSignal):Promise<unknown>;successorInvoiceLoad(actor:BillingReviewActor,organizationId:string,accountId:string,cycleId:string,signal:AbortSignal):Promise<FixtureSuccessorInvoice|null>;successorClose(actor:BillingReviewActor,organizationId:string,accountId:string,cycleId:string,quoteId:string,invoiceId:string,confirm:true,signal:AbortSignal):Promise<FixtureClosureStatus>;successorClosureLoad(actor:BillingReviewActor,organizationId:string,accountId:string,cycleId:string,signal:AbortSignal):Promise<FixtureSuccessorClosure|null>}{
 return Object.freeze({
  read(actor,request,signal){
   return fixtureTransaction(connections,actor,signal,async c=>{
    const refs=parseFixtureAccountDiscovery(oneValue(await c.query(ACCOUNTS,[request.organizationId])));
    if(request.kind==='discover')return refs;
    if(!refs.some(r=>r.accountId===request.accountId&&r.contractId===request.contractId))throw new BillingFixtureError('denied');
    const args=[request.organizationId,request.accountId];
    const quote=oneValue(await c.query(JOURNAL_LOAD,args)),invoice=oneValue(await c.query(INVOICE_LOAD,args)),closure=oneValue(await c.query(CYCLE_LOAD,args));
    if(request.kind==='journal-history')return {references:refs,quote,invoice,closure};
    if(request.kind==='cycle-history'){
     const raw=oneValue(await c.query(SUCCESSOR_DISCOVER,[...args,request.contractId]));
     if(raw===null)return {references:refs,quote,invoice,closure,successor:null};
     if(!obj(raw)||!id(raw.cycleId))return unavailable();
     const parent=parseFixtureSuccessor(raw,request.organizationId,request.accountId,raw.cycleId);
     if(parent.command.kind!=='quote'||parent.command.contractId!==request.contractId||closure===null)return unavailable();
     const nextArgs=[...args,parent.cycleId];
     const nextInvoice=parent.outcome.status==='committed-review-draft'?oneValue(await c.query(SUCCESSOR_INVOICE_LOAD,nextArgs)):null;
     const nextClosure=nextInvoice!==null?oneValue(await c.query(SUCCESSOR_CLOSURE_LOAD,nextArgs)):null;
     return {references:refs,quote,invoice,closure,successor:{quote:parent,invoice:nextInvoice,closure:nextClosure}};
    }
    const nextArgs=[...args,request.cycleId];
    const successor=request.cycleId===null?null:{quote:oneValue(await c.query(SUCCESSOR_LOAD,nextArgs)),invoice:oneValue(await c.query(SUCCESSOR_INVOICE_LOAD,nextArgs)),closure:oneValue(await c.query(SUCCESSOR_CLOSURE_LOAD,nextArgs))};
    return {references:refs,quote,invoice,closure,successor};
   });
  },
  discover(actor,organizationId,signal){
   if(!id(organizationId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureAccountDiscovery(oneValue(await c.query(ACCOUNTS,[organizationId]))));
  },
  successorReserve(actor,cycleId,priorQuoteId,priorInvoiceId,raw,confirm,signal){
   const command=parseBillingReviewCommand(raw);
   if(command.kind!=='quote'||!id(cycleId)||!id(priorQuoteId)||!id(priorInvoiceId)||confirm!==true)return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureReservation(oneValue(await c.query(SUCCESSOR_RESERVE,[command.organizationId,command.accountId,cycleId,priorQuoteId,priorInvoiceId,command.contractId,command.requestId,command.additionalDatabaseGb,command.managedStorageTb,command.interval,true]))));
  },
  successorQuote(actor,cycleId,raw,signal){
   const command=parseBillingReviewCommand(raw);
   if(command.kind!=='quote'||!id(cycleId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>{
    const value=oneValue(await c.query(SUCCESSOR_QUOTE,[command.organizationId,command.accountId,cycleId,command.contractId,command.requestId,command.additionalDatabaseGb,command.managedStorageTb,command.interval]));
    projectBillingReviewQuote(command,value,clock());return value;
   });
  },
  successorLoad(actor,organizationId,accountId,cycleId,signal){
   if(!id(organizationId)||!id(accountId)||!id(cycleId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureSuccessor(oneValue(await c.query(SUCCESSOR_LOAD,[organizationId,accountId,cycleId])),organizationId,accountId,cycleId));
  },
  successorInvoiceReserve(actor,cycleId,raw,signal){
   const command=parseBillingReviewCommand(raw);
   if(command.kind!=='confirm-invoice'||!id(cycleId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureReservation(oneValue(await c.query(SUCCESSOR_INVOICE_RESERVE,[command.organizationId,command.accountId,cycleId,command.quoteId,command.requestId,command.confirm]))));
  },
  successorInvoice(actor,cycleId,raw,signal){
   const command=parseBillingReviewCommand(raw);
   if(command.kind!=='confirm-invoice'||!id(cycleId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>{
    const value=oneValue(await c.query(SUCCESSOR_INVOICE,[command.organizationId,command.accountId,cycleId,command.quoteId,command.requestId,command.confirm]));
    if(!obj(value)||!exact(value,['draftId'])||value.draftId===command.quoteId)return unavailable();
    projectBillingReviewReceipt(command,value.draftId);
    return Object.freeze({draftId:value.draftId});
   });
  },
  successorInvoiceLoad(actor,organizationId,accountId,cycleId,signal){
   if(!id(organizationId)||!id(accountId)||!id(cycleId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>{
    const parent=parseFixtureSuccessor(oneValue(await c.query(SUCCESSOR_LOAD,[organizationId,accountId,cycleId])),organizationId,accountId,cycleId);
    return parseFixtureSuccessorInvoice(oneValue(await c.query(SUCCESSOR_INVOICE_LOAD,[organizationId,accountId,cycleId])),organizationId,accountId,cycleId,parent);
   });
  },
  successorClose(actor,organizationId,accountId,cycleId,quoteId,invoiceId,confirm,signal){
   if(!id(organizationId)||!id(accountId)||!id(cycleId)||!id(quoteId)||!id(invoiceId)||confirm!==true)return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseClosureStatus(oneValue(await c.query(SUCCESSOR_CLOSE,[organizationId,accountId,cycleId,quoteId,invoiceId,true]))));
  },
  successorClosureLoad(actor,organizationId,accountId,cycleId,signal){
   if(!id(organizationId)||!id(accountId)||!id(cycleId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>{
    const args=[organizationId,accountId,cycleId];
    const parent=parseFixtureSuccessor(oneValue(await c.query(SUCCESSOR_LOAD,args)),organizationId,accountId,cycleId);
    const raw=oneValue(await c.query(SUCCESSOR_CLOSURE_LOAD,args));
    if(raw===null)return null;
    const invoice=parseFixtureSuccessorInvoice(oneValue(await c.query(SUCCESSOR_INVOICE_LOAD,args)),organizationId,accountId,cycleId,parent);
    return parseFixtureSuccessorClosure(raw,organizationId,accountId,cycleId,parent,invoice);
   });
  },
  closeCycle(actor,organizationId,accountId,quoteId,invoiceId,confirm,signal){
   if(!id(organizationId)||!id(accountId)||!id(quoteId)||!id(invoiceId)||confirm!==true)return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseClosureStatus(oneValue(await c.query(CLOSE_CYCLE,[organizationId,accountId,quoteId,invoiceId,true]))));
  },
  cycleLoad(actor,organizationId,accountId,signal){
   if(!id(organizationId)||!id(accountId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureClosedCycle(oneValue(await c.query(CYCLE_LOAD,[organizationId,accountId])),organizationId,accountId));
  },
  invoiceReserve(actor,raw,signal){
   const command=parseBillingReviewCommand(raw);
   if(command.kind!=='confirm-invoice')return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureReservation(oneValue(await c.query(INVOICE_RESERVE,[command.organizationId,command.accountId,command.quoteId,command.requestId,command.confirm]))));
  },
  invoiceLoad(actor,organizationId,accountId,signal){
   if(!id(organizationId)||!id(accountId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureInvoiceJournal(oneValue(await c.query(INVOICE_LOAD,[organizationId,accountId])),organizationId,accountId));
  },
  journalInvoice(actor,raw,signal){
   const command=parseBillingReviewCommand(raw);
   if(command.kind!=='confirm-invoice')return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>{
    const value=oneValue(await c.query(JOURNAL_INVOICE,[command.organizationId,command.accountId,command.quoteId,command.requestId,command.confirm]));
    if(!obj(value)||!exact(value,['draftId']))return unavailable();
    projectBillingReviewReceipt(command,value.draftId);
    return Object.freeze({draftId:value.draftId});
   });
  },
  journalQuote(actor,raw,signal){
   const command=parseBillingReviewCommand(raw);
   if(command.kind!=='quote')return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>{
    const value=oneValue(await c.query(JOURNAL_QUOTE,[command.organizationId,command.accountId,command.contractId,command.requestId,command.additionalDatabaseGb,command.managedStorageTb,command.interval]));
    projectBillingReviewQuote(command,value,clock());
    return value;
   });
  },
  journalReserve(actor,raw,signal){
   const command=parseBillingReviewCommand(raw);
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureReservation(oneValue(await c.query(JOURNAL_RESERVE,commandArgs(command)))));
  },
  journalLoad(actor,organizationId,accountId,signal){
   if(!id(organizationId)||!id(accountId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureJournalEntry(oneValue(await c.query(JOURNAL_LOAD,[organizationId,accountId])),organizationId,accountId));
  },
  reconcile(actor,raw,signal){
   const command=parseBillingReviewCommand(raw);
   const args=commandArgs(command);
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureOutcome(oneValue(await c.query(RECONCILE,args)),command));
  },
  runCommitted(actor,raw,signal){
   const command:BillingReviewCommand=parseBillingReviewCommand(raw);
   return fixtureTransaction(connections,actor,signal,async c=>{
    if(command.kind==='quote'){
     const value=oneValue(await c.query(QUOTE,[command.organizationId,command.accountId,command.contractId,command.requestId,command.additionalDatabaseGb,command.managedStorageTb,command.interval]));
     // Validate before COMMIT; service independently validates returned data.
     projectBillingReviewQuote(command,value,clock());
     return value;
    }
    const value=oneValue(await c.query(INVOICE,[command.organizationId,command.accountId,command.quoteId,command.requestId,command.confirm]));
    if(!obj(value)||!exact(value,['draftId']))return unavailable();
    projectBillingReviewReceipt(command,value.draftId);
    return Object.freeze({draftId:value.draftId});
   });
  }
 });
}
