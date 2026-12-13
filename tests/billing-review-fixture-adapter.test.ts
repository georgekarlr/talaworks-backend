import test from 'node:test';
import assert from 'node:assert/strict';
import {createBillingFixtureAdapter,BillingFixtureError,type BillingFixtureConnection,parseFixtureAccountDiscovery,parseFixtureInvoiceJournal,parseFixtureClosedCycle,parseFixtureSuccessor,parseFixtureSuccessorInvoice,parseFixtureSuccessorClosure} from '../src/http/billing-review-fixture-adapter.ts';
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
function fixture(options:{guard?:boolean;value?:unknown;successorParent?:unknown;successorClosure?:unknown;failAt?:string;failure?:unknown;onQuery?:(sql:string)=>void}={}){
 const calls:{sql:string;params?:readonly unknown[]}[]=[],releases:boolean[]=[];
 let connects=0;
 const c:BillingFixtureConnection={async query(sql,params){
  calls.push({sql,params});options.onQuery?.(sql);
  if(options.failAt&&sql.includes(options.failAt))throw options.failure??Error('connection lost');
  if(sql.startsWith('SELECT (session_user='))return {rows:[{value:options.guard??true}]};
  if(sql.includes('fixture_api.quote(')||sql.includes('fixture_api.successor_quote('))return {rows:[{value:options.value??quote}]};
  if(sql.includes('fixture_api.successor_close('))return {rows:[{value:options.value??{status:'closed'}}]};
  if(sql.includes('fixture_api.successor_closure_load('))return {rows:[{value:options.successorClosure??null}]};
  if(sql.includes('fixture_api.successor_load('))return {rows:[{value:options.successorParent}]};
  if(sql.includes('fixture_api.successor_invoice_load('))return {rows:[{value:options.value??null}]};
  if(sql.includes('fixture_api.successor_invoice_reserve('))return {rows:[{value:options.value??{status:'reserved'}}]};
  if(sql.includes('fixture_api.successor_invoice('))return {rows:[{value:options.value??{draftId:id(11)}}]};
  if(sql.includes('fixture_api.successor_reserve('))return {rows:[{value:options.value??{status:'reserved'}}]};
  if(sql.includes('fixture_api.invoice(')||sql.includes('fixture_api.journal_invoice('))return {rows:[{value:options.value??{draftId:id(11)}}]};
  if(sql.includes('fixture_api.invoice_reserve('))return {rows:[{value:options.value??{status:'reserved'}}]};
  if(sql.includes('fixture_api.close_cycle('))return {rows:[{value:options.value??{status:'closed'}}]};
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

test('invoice reservation and execution reject malformed confirmation synchronously before connecting',()=>{
 const f=fixture();
 const bad={...invoice,confirm:false} as unknown as typeof invoice;
 assert.throws(()=>f.adapter.invoiceReserve(actor,bad,signal()),RangeError);
 assert.throws(()=>f.adapter.journalInvoice(actor,bad,signal()),RangeError);
 assert.equal(f.connects(),0);assert.deepEqual(f.calls,[]);
});
test('valid invoice reservation and bound execution use fixed distinct wrapper calls',async()=>{
 const f=fixture();
 assert.equal(await f.adapter.invoiceReserve(actor,invoice,signal()),'reserved');
 assert.deepEqual(f.calls.find(x=>x.sql.includes('fixture_api.invoice_reserve('))?.params,[id(1),id(2),id(9),id(10),true]);
 assert.deepEqual(await f.adapter.journalInvoice(actor,invoice,signal()),{draftId:id(11)});
 assert.deepEqual(f.calls.find(x=>x.sql.includes('fixture_api.journal_invoice('))?.params,[id(1),id(2),id(9),id(10),true]);
 assert.equal(f.calls.filter(x=>x.sql==='COMMIT').length,2);
 assert.deepEqual(f.releases,[true,true]);
});
test('invoice journal projection requires exact scope, contract and nonpayable historical outcome',()=>{
 const outcome={kind:'confirm-invoice',organizationId:id(1),accountId:id(2),requestId:id(10),status:'committed-review-draft',draftId:id(11),payable:false};
 const raw={contractId:id(3),command:invoice,outcome};
 assert.deepEqual(parseFixtureInvoiceJournal(raw,id(1),id(2)),raw);
 assert.equal(parseFixtureInvoiceJournal(null,id(1),id(2)),null);
 for(const value of [{...raw,contractId:'bad'},{...raw,outcome:{...outcome,payable:true}},{...raw,outcome:{...outcome,requestId:id(99)}},{...raw,command}, {...raw,extra:true}])assert.throws(()=>parseFixtureInvoiceJournal(value,id(1),id(2)));
 assert.throws(()=>parseFixtureInvoiceJournal(raw,id(99),id(2)));
});

test('closure requires explicit confirmation and exact identifiers before connecting',async()=>{
 const f=fixture();
 await assert.rejects(f.adapter.closeCycle(actor,id(1),id(2),id(9),id(11),false as true,signal()),isFailure('unavailable'));
 await assert.rejects(f.adapter.closeCycle(actor,id(1),id(2),'bad',id(11),true,signal()),isFailure('unavailable'));
 assert.equal(f.connects(),0);assert.deepEqual(f.calls,[]);
 assert.equal(await f.adapter.closeCycle(actor,id(1),id(2),id(9),id(11),true,signal()),'closed');
 assert.deepEqual(f.calls.find(x=>x.sql.includes('fixture_api.close_cycle('))?.params,[id(1),id(2),id(9),id(11),true]);
 assert.equal(f.calls.at(-1)?.sql,'COMMIT');
});
test('closure status is validated before commit and conflict is not retried',async()=>{
 const malformed=fixture({value:{status:'closed',payable:true}});
 await assert.rejects(malformed.adapter.closeCycle(actor,id(1),id(2),id(9),id(11),true,signal()),isFailure('unavailable'));
 assert.equal(malformed.calls.at(-1)?.sql,'ROLLBACK');
 const conflict=fixture({failAt:'fixture_api.close_cycle(',failure:{code:'40001'}});
 await assert.rejects(conflict.adapter.closeCycle(actor,id(1),id(2),id(9),id(11),true,signal()),isFailure('conflict'));
 assert.equal(conflict.connects(),1);assert.equal(conflict.calls.at(-1)?.sql,'ROLLBACK');
});
test('closed cycle projection preserves only exact nonpayable scoped draft references',()=>{
 const marker={status:'closed',organizationId:id(1),accountId:id(2),quoteId:id(9),invoiceId:id(11),payable:false};
 assert.deepEqual(parseFixtureClosedCycle(marker,id(1),id(2)),marker);
 assert.equal(parseFixtureClosedCycle(null,id(1),id(2)),null);
 for(const raw of [{...marker,quoteId:'bad'},{...marker,invoiceId:null},{...marker,payable:true},{...marker,canRotate:true}])assert.throws(()=>parseFixtureClosedCycle(raw,id(1),id(2)));
 assert.throws(()=>parseFixtureClosedCycle(marker,id(99),id(2)));
});

test('successor reservation validates confirmation and parameterizes exact cycle and predecessor',async()=>{
 const f=fixture();
 await assert.rejects(f.adapter.successorReserve(actor,id(12),id(13),id(14),command,false as true,signal()),isFailure('unavailable'));
 await assert.rejects(f.adapter.successorReserve(actor,'bad',id(13),id(14),command,true,signal()),isFailure('unavailable'));
 assert.equal(f.connects(),0);
 assert.equal(await f.adapter.successorReserve(actor,id(12),id(13),id(14),command,true,signal()),'reserved');
 assert.deepEqual(f.calls.find(x=>x.sql.includes('fixture_api.successor_reserve('))?.params,[id(1),id(2),id(12),id(13),id(14),id(3),id(4),5,1,'annual',true]);
 assert.deepEqual(await f.adapter.successorQuote(actor,id(12),command,signal()),quote);
 assert.deepEqual(f.calls.find(x=>x.sql.includes('fixture_api.successor_quote('))?.params,[id(1),id(2),id(12),id(3),id(4),5,1,'annual']);
});
test('successor conflict rolls back without automatic retry',async()=>{
 const f=fixture({failAt:'fixture_api.successor_reserve(',failure:{code:'40001'}});
 await assert.rejects(f.adapter.successorReserve(actor,id(12),id(13),id(14),command,true,signal()),isFailure('conflict'));
 assert.equal(f.connects(),1);assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');
});
test('successor projection rejects either predecessor identity as its new committed draft',()=>{
 const outcome={kind:'quote',organizationId:id(1),accountId:id(2),requestId:id(4),status:'committed-review-draft',draftId:id(9),payable:false};
 const raw={cycleId:id(12),priorQuoteId:id(13),priorInvoiceId:id(14),command,outcome};
 assert.deepEqual(parseFixtureSuccessor(raw,id(1),id(2),id(12)),raw);
 for(const draftId of [id(13),id(14)])assert.throws(()=>parseFixtureSuccessor({...raw,outcome:{...outcome,draftId}},id(1),id(2),id(12)));
 assert.throws(()=>parseFixtureSuccessor(raw,id(1),id(2),id(99)));
});

const parentRaw={cycleId:id(12),priorQuoteId:id(13),priorInvoiceId:id(14),command,outcome:{kind:'quote',organizationId:id(1),accountId:id(2),requestId:id(4),status:'committed-review-draft',draftId:id(9),payable:false}};
const parent=parseFixtureSuccessor(parentRaw,id(1),id(2),id(12));
const successorInvoiceRaw={cycleId:id(12),priorQuoteId:id(13),priorInvoiceId:id(14),contractId:id(3),command:invoice,outcome:{kind:'confirm-invoice',organizationId:id(1),accountId:id(2),requestId:id(10),status:'committed-review-draft',draftId:id(11),payable:false}};
test('successor invoice adapter uses distinct exact parameterized wrappers',async()=>{
 const f=fixture();
 assert.throws(()=>f.adapter.successorInvoiceReserve(actor,id(12),{...invoice,confirm:false} as unknown as typeof invoice,signal()),RangeError);
 await assert.rejects(f.adapter.successorInvoice(actor,'bad',invoice,signal()),isFailure('unavailable'));
 assert.equal(f.connects(),0);
 assert.equal(await f.adapter.successorInvoiceReserve(actor,id(12),invoice,signal()),'reserved');
 assert.deepEqual(await f.adapter.successorInvoice(actor,id(12),invoice,signal()),{draftId:id(11)});
 for(const name of ['successor_invoice_reserve','successor_invoice'])assert.deepEqual(f.calls.find(x=>x.sql.includes('fixture_api.'+name+'('))?.params,[id(1),id(2),id(12),id(9),id(10),true]);
});
test('successor invoice load checks exact committed parent, scope and immutable outcome',async()=>{
 const f=fixture({value:successorInvoiceRaw,successorParent:parentRaw});
 assert.deepEqual(await f.adapter.successorInvoiceLoad(actor,id(1),id(2),id(12),signal()),successorInvoiceRaw);
 assert.deepEqual(f.calls.filter(x=>x.sql.includes('fixture_api.successor_')&&x.sql.includes('load(')).map(x=>x.params),[[id(1),id(2),id(12)],[id(1),id(2),id(12)]]);
 assert.equal(parseFixtureSuccessorInvoice(null,id(1),id(2),id(12),parent),null);
 for(const raw of [{...successorInvoiceRaw,priorInvoiceId:id(99)},{...successorInvoiceRaw,contractId:id(99)},{...successorInvoiceRaw,command:{...invoice,quoteId:id(13)}},{...successorInvoiceRaw,command:{...invoice,requestId:id(4)},outcome:{...successorInvoiceRaw.outcome,requestId:id(4)}},{...successorInvoiceRaw,outcome:{...successorInvoiceRaw.outcome,payable:true}},...[9,13,14].map(n=>({...successorInvoiceRaw,outcome:{...successorInvoiceRaw.outcome,draftId:id(n)}}))])assert.throws(()=>parseFixtureSuccessorInvoice(raw,id(1),id(2),id(12),parent));
 const malformed=fixture({value:{...successorInvoiceRaw,priorQuoteId:id(99)},successorParent:parentRaw});
 await assert.rejects(malformed.adapter.successorInvoiceLoad(actor,id(1),id(2),id(12),signal()),isFailure('unavailable'));
 assert.equal(malformed.calls.at(-1)?.sql,'ROLLBACK');
});
test('successor invoice conflict and lost acknowledgment do not auto-retry',async()=>{
 const f=fixture({failAt:'fixture_api.successor_invoice_reserve(',failure:{code:'40001'}});
 await assert.rejects(f.adapter.successorInvoiceReserve(actor,id(12),invoice,signal()),isFailure('conflict'));
 assert.equal(f.connects(),1);assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');
 const lost=fixture({failAt:'COMMIT'});
 await assert.rejects(lost.adapter.successorInvoice(actor,id(12),invoice,signal()),isFailure('unknown-outcome'));
 assert.equal(lost.connects(),1);
});

const successorClosureRaw={status:'closed',organizationId:id(1),accountId:id(2),cycleId:id(12),priorQuoteId:id(13),priorInvoiceId:id(14),quoteId:id(9),invoiceId:id(11),payable:false};
test('successor closure exact confirmation uses fixed parameterized wrapper',async()=>{
 const f=fixture();
 await assert.rejects(f.adapter.successorClose(actor,id(1),id(2),id(12),id(9),id(11),false as true,signal()),isFailure('unavailable'));
 assert.equal(f.connects(),0);
 assert.equal(await f.adapter.successorClose(actor,id(1),id(2),id(12),id(9),id(11),true,signal()),'closed');
 assert.deepEqual(f.calls.find(x=>x.sql.includes('fixture_api.successor_close('))?.params,[id(1),id(2),id(12),id(9),id(11),true]);
});
test('successor closure projection revalidates both exact journals in one transaction',async()=>{
 const f=fixture({successorParent:parentRaw,successorClosure:successorClosureRaw,value:successorInvoiceRaw});
 assert.deepEqual(await f.adapter.successorClosureLoad(actor,id(1),id(2),id(12),signal()),successorClosureRaw);
 const i=parseFixtureSuccessorInvoice(successorInvoiceRaw,id(1),id(2),id(12),parent);
 for(const key of ['organizationId','accountId','cycleId','priorQuoteId','priorInvoiceId','quoteId','invoiceId'])assert.throws(()=>parseFixtureSuccessorClosure({...successorClosureRaw,[key]:id(99)},id(1),id(2),id(12),parent,i));
 assert.throws(()=>parseFixtureSuccessorClosure({...successorClosureRaw,payable:true},id(1),id(2),id(12),parent,i));
 assert.throws(()=>parseFixtureSuccessorClosure(successorClosureRaw,id(1),id(2),id(12),parent,null));
});
test('successor closure serialization and unknown commit fail without automatic replay',async()=>{
 const f=fixture({failAt:'fixture_api.successor_close(',failure:{code:'40001'}});
 await assert.rejects(f.adapter.successorClose(actor,id(1),id(2),id(12),id(9),id(11),true,signal()),isFailure('conflict'));
 assert.equal(f.connects(),1);
 const lost=fixture({failAt:'COMMIT'});
 await assert.rejects(lost.adapter.successorClose(actor,id(1),id(2),id(12),id(9),id(11),true,signal()),isFailure('unknown-outcome'));
 assert.equal(lost.connects(),1);
});
