// Disposable fixture protocol only. No pg import, pool factory, DSN, credentials,
// runtime registration or application grants. The native fixture rolls back
// the NOLOGIN role and its schema; a real transport cannot use this adapter.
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
export function createBillingFixtureAdapter(connections:BillingFixtureConnections,clock:()=>number=Date.now):BillingReviewTransactionPort&{discover(actor:BillingReviewActor,organizationId:string,signal:AbortSignal):Promise<readonly BillingFixtureAccount[]>}{
 return Object.freeze({
  discover(actor,organizationId,signal){
   if(!id(organizationId))return Promise.reject(new BillingFixtureError('unavailable'));
   return fixtureTransaction(connections,actor,signal,async c=>parseFixtureAccountDiscovery(oneValue(await c.query(ACCOUNTS,[organizationId]))));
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
