import test from 'node:test';
import assert from 'node:assert/strict';
import {createBillingFixtureAdapter,BillingFixtureError,type BillingFixtureConnection,parseFixtureAccountDiscovery} from '../src/http/billing-review-fixture-adapter.ts';
import {createBillingReviewService} from '../src/http/billing-review-service.ts';
import {parseBillingReviewCommand} from '../src/http/billing-review-contract.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const time=Date.parse('2026-12-13T00:00:00.000Z');
const actor={principalId:id(5),sessionId:id(6)};
const command=parseBillingReviewCommand({kind:'quote',organizationId:id(1),accountId:id(2),contractId:id(3),requestId:id(4),additionalDatabaseGb:5,managedStorageTb:1,interval:'annual'});
const invoice=parseBillingReviewCommand({kind:'confirm-invoice',organizationId:id(1),accountId:id(2),quoteId:id(9),requestId:id(10),confirm:true});
const account={accountId:id(2),contractId:id(3),pricingVersion:'2026.12-standard-v1'};
const quote={draftId:id(9),pricingVersion:'2026.12-standard-v1',currency:'USD',billableMembers:2,additionalDatabaseGb:5,managedStorageTb:1,interval:'annual',baseMonthlyCents:2900,additionalMembersMonthlyCents:100,databaseMonthlyCents:500,managedStorageMonthlyCents:1000,monthlyTotalCents:4500,intervalTotalCents:54000,includedDatabaseGb:1,totalDatabaseGb:6,expiresAt:'2026-12-13T00:15:00.000Z'};
const signal=()=>new AbortController().signal;
function fixture(options:{guard?:boolean;value?:unknown;failAt?:string;failure?:unknown;onQuery?:(sql:string)=>void}={}){
 const calls:{sql:string;params?:readonly unknown[]}[]=[],releases:boolean[]=[];
 let connects=0;
 const c:BillingFixtureConnection={async query(sql,params){
  calls.push({sql,params});options.onQuery?.(sql);
  if(options.failAt&&sql.includes(options.failAt))throw options.failure??Error('connection lost');
  if(sql.startsWith('SELECT (session_user='))return {rows:[{value:options.guard??true}]};
  if(sql.includes('fixture_api.quote('))return {rows:[{value:options.value??quote}]};
  if(sql.includes('fixture_api.invoice('))return {rows:[{value:options.value??{draftId:id(11)}}]};
  if(sql.includes('fixture_api.accounts('))return {rows:[{value:options.value??[account]}]};
  return {rows:[]};
 },release(destroy){releases.push(destroy);}};
 const adapter=createBillingFixtureAdapter({async connect(){connects++;return c;}},()=>time);
 return {adapter,calls,releases,connects:()=>connects};
}
const isFailure=(kind:string)=>(error:unknown)=>error instanceof BillingFixtureError&&error.kind===kind;
test('synthetic adapter and billing service compose with exact actor, fixed parameterized query, commit and disposal',async()=>{
 const f=fixture(),service=createBillingReviewService(f.adapter,()=>time);
 const r=await service.execute(command,async()=>actor,signal());
 assert.equal(r.draftId,id(9));assert.equal(r.payable,false);
 const sql=f.calls.map(x=>x.sql);
 assert.equal(sql[1],'BEGIN ISOLATION LEVEL SERIALIZABLE');
 assert.ok(sql.includes('SET LOCAL ROLE tw_billing_review_fixture'));
 const bind=f.calls.find(x=>x.sql.includes("set_config('request.jwt.claims'"))!;
 assert.deepEqual(bind.params,[JSON.stringify({sub:actor.principalId,session_id:actor.sessionId,role:'authenticated',is_anonymous:false}),actor.principalId]);
 const q=f.calls.find(x=>x.sql.includes('fixture_api.quote('))!;
 assert.deepEqual(q.params,[id(1),id(2),id(3),id(4),5,1,'annual']);
 assert.equal(sql.at(-1),'COMMIT');assert.deepEqual(f.releases,[true]);
});
test('fixture gate denies execution before BEGIN or role switch',async()=>{
 const f=fixture({guard:false});
 await assert.rejects(f.adapter.runCommitted(actor,command,signal()),isFailure('unavailable'));
 assert.equal(f.calls.length,1);assert.deepEqual(f.releases,[true]);
 await assert.rejects(f.adapter.runCommitted({principalId:'bad',sessionId:id(6)},command,signal()),isFailure('unavailable'));
 assert.equal(f.connects(),1);
});
test('invalid quote projection rolls back before commit',async()=>{
 const f=fixture({value:{...quote,monthlyTotalCents:1}});
 await assert.rejects(f.adapter.runCommitted(actor,command,signal()),isFailure('unavailable'));
 assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');assert.ok(!f.calls.some(x=>x.sql==='COMMIT'));
 assert.deepEqual(f.releases,[true]);
});
test('precommit denial and serialization conflict roll back without automatic retry',async()=>{
 for(const [code,kind] of [['42501','denied'],['40001','conflict'],['23505','conflict']]){
  const f=fixture({failAt:'fixture_api.quote(',failure:{code}});
  await assert.rejects(f.adapter.runCommitted(actor,command,signal()),isFailure(kind));
  assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');assert.equal(f.connects(),1);
 }
});
test('uncertain commit outcome is never reported as success or retried',async()=>{
 const f=fixture({failAt:'COMMIT'});
 await assert.rejects(f.adapter.runCommitted(actor,invoice,signal()),isFailure('unknown-outcome'));
 assert.equal(f.calls.filter(x=>x.sql==='COMMIT').length,1);assert.equal(f.connects(),1);assert.deepEqual(f.releases,[true]);
});
test('cancellation after command but before commit rolls back',async()=>{
 const controller=new AbortController();
 const f=fixture({onQuery(sql){if(sql.includes('fixture_api.quote('))controller.abort();}});
 await assert.rejects(f.adapter.runCommitted(actor,command,controller.signal));
 assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');assert.ok(!f.calls.some(x=>x.sql==='COMMIT'));
});
test('account discovery and nonpayable invoice use bounded exact projections',async()=>{
 const f=fixture();
 assert.deepEqual(await f.adapter.discover(actor,id(1),signal()),[account]);
 assert.ok(Object.isFrozen(parseFixtureAccountDiscovery([account])));
 for(const value of [[account,account],[{...account,payerPrincipalId:id(5)}],[{...account,pricingVersion:'unknown'}],Array.from({length:101},()=>account)])assert.throws(()=>parseFixtureAccountDiscovery(value));
 const r=await createBillingReviewService(f.adapter,()=>time).execute(invoice,async()=>actor,signal());
 assert.equal(r.draftId,id(11));assert.equal(r.payable,false);
});
