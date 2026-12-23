import test from 'node:test';
import assert from 'node:assert/strict';
import {BILLING_READ_PATH,BILLING_READ_VERSION,createBillingReadService,projectCompletedBillingHistory,projectOriginalBillingJournal,projectBillingCycleHistory} from '../src/http/billing-review-read-service.ts';
import {createBillingReadCandidate} from '../src/workers/billing-read-candidate.ts';
import {createBillingFixtureAdapter} from '../src/http/billing-review-fixture-adapter.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const actor={principalId:id(2),sessionId:id(3)},scope={organizationId:id(1),...actor};
const discovery={kind:'discover',organizationId:id(1)} as const;
const query={kind:'completed-history',organizationId:id(1),accountId:id(4),contractId:id(5),cycleId:id(10)} as const;
const refs=[{accountId:id(4),contractId:id(5),pricingVersion:'2026.12-standard-v1'}];
const outcome=(kind:string,requestId:string,draftId:string)=>({kind,organizationId:id(1),accountId:id(4),requestId,status:'committed-review-draft',draftId,payable:false});
const quote={command:{kind:'quote',organizationId:id(1),accountId:id(4),contractId:id(5),requestId:id(6),additionalDatabaseGb:5,managedStorageTb:1,interval:'annual'},outcome:outcome('quote',id(6),id(7))};
const invoice={contractId:id(5),command:{kind:'confirm-invoice',organizationId:id(1),accountId:id(4),requestId:id(8),quoteId:id(7),confirm:true},outcome:outcome('confirm-invoice',id(8),id(9))};
const closure={status:'closed',organizationId:id(1),accountId:id(4),quoteId:id(7),invoiceId:id(9),payable:false};
const link={cycleId:id(10),priorQuoteId:id(7),priorInvoiceId:id(9)};
const successor={quote:{...link,command:{...quote.command,requestId:id(11)},outcome:outcome('quote',id(11),id(12))},invoice:{...link,...invoice,command:{...invoice.command,requestId:id(13),quoteId:id(12)},outcome:outcome('confirm-invoice',id(13),id(14))},closure:{...link,...closure,quoteId:id(12),invoiceId:id(14)}};
const history={references:refs,quote,invoice,closure,successor};
const sig=()=>new AbortController().signal;
test('read-only boundary returns scoped discovery and exact completed history',async()=>{
 let calls=0,verified=0;
 const reader=createBillingReadService({async read(a,q){calls++;assert.deepEqual(a,actor);assert.ok(Object.isFrozen(a));return q.kind==='discover'?refs:history;}});
 const verify=async()=>{verified++;return actor;};
 assert.deepEqual(await reader.read(discovery,verify,sig()),{version:BILLING_READ_VERSION,kind:'discover',scope,payload:{references:refs}});
 const result=await reader.read(query,verify,sig());assert.deepEqual(result.payload,history);assert.equal(calls,2);assert.equal(verified,4);
});
test('completed history rejects missing closure, cross-account, repeated identity and extra data',()=>{
 for(const raw of [{...history,closure:null},{...history,references:[]},{...history,quote:{...quote,command:{...quote.command,contractId:id(99)}}},{...history,successor:{...successor,closure:{...successor.closure,payable:true}}},{...history,successor:{...successor,invoice:{...successor.invoice,command:{...successor.invoice.command,requestId:id(8)},outcome:outcome('confirm-invoice',id(8),id(14))}}},{...history,extra:true}])assert.throws(()=>projectCompletedBillingHistory(raw,query));
 assert.throws(()=>projectCompletedBillingHistory(history,{...query,cycleId:null}));
 assert.deepEqual(projectCompletedBillingHistory({...history,successor:null},{...query,cycleId:null}).successor,null);
});
test('caller cannot supply identity, and changed or cancelled session suppresses result',async()=>{
 let calls=0,verifies=0;
 const reader=createBillingReadService({async read(){calls++;return refs;}});
 await assert.rejects(reader.read({...discovery,principalId:id(2)},async()=>actor,sig()),RangeError);
 assert.equal(calls,0);
 await assert.rejects(reader.read(discovery,async()=>++verifies===1?actor:{...actor,sessionId:id(99)},sig()));
 assert.equal(calls,1);
 const cancel=new AbortController();cancel.abort();await assert.rejects(reader.read(discovery,async()=>actor,cancel.signal));assert.equal(calls,1);
});
test('candidate is disabled by default and validates fixed route, origin, auth and framing',async()=>{
 let calls=0;
 const config={apiOrigin:'https://api.example.test',frontendOrigin:'https://app.example.test',port:{async read(){calls++;return refs;}},verify:async()=>actor,limit:async()=>true};
 const request=(headers:Record<string,string>={},path=BILLING_READ_PATH)=>new Request(config.apiOrigin+path,{method:'POST',headers:{'content-type':'application/json',authorization:'Bearer a.b.c',origin:config.frontendOrigin,...headers},body:JSON.stringify(discovery)});
 assert.equal((await createBillingReadCandidate(config)(request())).status,503);assert.equal(calls,0);
 const handler=createBillingReadCandidate({...config,candidateReviewed:true});
 for(const [req,status] of [[request({origin:'https://wrong.test'}),403],[request({authorization:'wrong'}),401],[request({'content-length':'1025'}),413],[request({},BILLING_READ_PATH+'?x=1'),503]] as const)assert.equal((await handler(req)).status,status);
 assert.equal(calls,0);
 const response=await handler(request());assert.equal(response.status,200);assert.equal(response.headers.get('cache-control'),'private, no-store');assert.deepEqual(await response.json(),{version:BILLING_READ_VERSION,kind:'discover',scope,payload:{references:refs}});
});
test('fixture read obtains exact selected history in one serializable transaction and no write calls',async()=>{
 const calls:string[]=[];
 const port=createBillingFixtureAdapter({async connect(){return {async query(sql){
  calls.push(sql);
  if(sql.startsWith('SELECT (session_user='))return {rows:[{value:true}]};
  const map=[['fixture_api.accounts(',refs],['fixture_api.journal_load(',quote],['fixture_api.invoice_load(',invoice],['fixture_api.cycle_load(',closure],['fixture_api.successor_load(',successor.quote],['fixture_api.successor_invoice_load(',successor.invoice],['fixture_api.successor_closure_load(',successor.closure]] as const;
  for(const [key,value] of map)if(sql.includes(key))return {rows:[{value}]};
  return {rows:[]};
 },release(){}};}});
 assert.deepEqual((await createBillingReadService(port).read(query,async()=>actor,sig())).payload,history);
 assert.equal(calls.filter(s=>s==='BEGIN ISOLATION LEVEL SERIALIZABLE').length,1);assert.equal(calls.filter(s=>s==='COMMIT').length,1);
 assert.equal(calls.filter(s=>s.includes('fixture_api.')&&!s.includes('_load(')&&!s.includes('.accounts(')).length,0);
});

const originalQuery={kind:'journal-history',organizationId:id(1),accountId:id(4),contractId:id(5)} as const;
const pendingQuote={...quote,outcome:{...quote.outcome,status:'not-observed',draftId:null}};
const pendingInvoice={...invoice,outcome:{...invoice.outcome,status:'not-observed',draftId:null}};
const original=(q:unknown,i:unknown,c:unknown)=>({references:refs,quote:q,invoice:i,closure:c});
test('original journal read supports empty, unresolved, committed and closed evidence without write authority',async()=>{
 for(const v of [original(null,null,null),original(pendingQuote,null,null),original(quote,null,null),original(quote,pendingInvoice,null),original(quote,invoice,null),original(quote,invoice,closure)]){
  const reader=createBillingReadService({async read(_actor,request){assert.deepEqual(request,originalQuery);return v;}});
  assert.deepEqual(await reader.read(originalQuery,async()=>actor,sig()),{version:BILLING_READ_VERSION,kind:'journal-history',scope,payload:v});
 }
});
test('original journal rejects contradictory parent, outcome, selected contract, request and closure',()=>{
 for(const v of [original(null,invoice,null),original(pendingQuote,pendingInvoice,null),original(quote,pendingInvoice,closure),original(quote,null,closure),original({...pendingQuote,outcome:{...pendingQuote.outcome,draftId:id(99)}},null,null),original(quote,{...invoice,contractId:id(99)},null),original(quote,{...invoice,command:{...invoice.command,requestId:id(6)},outcome:outcome('confirm-invoice',id(6),id(9))},null),original(quote,{...invoice,outcome:{...invoice.outcome,draftId:id(7)}},null),{...original(quote,invoice,closure),successor:null}]){
  assert.throws(()=>projectOriginalBillingJournal(v,originalQuery));
 }
});
test('original fixture journal reads one transaction without successor lookup or mutation',async()=>{
 const calls:string[]=[];
 const port=createBillingFixtureAdapter({async connect(){return {async query(sql){
  calls.push(sql);if(sql.startsWith('SELECT (session_user='))return {rows:[{value:true}]};
  if(sql.includes('fixture_api.accounts('))return {rows:[{value:refs}]};
  if(sql.includes('fixture_api.journal_load('))return {rows:[{value:pendingQuote}]};
  if(sql.includes('fixture_api.invoice_load(')||sql.includes('fixture_api.cycle_load('))return {rows:[{value:null}]};
  return {rows:[]};
 },release(){}};}});
 assert.deepEqual((await createBillingReadService(port).read(originalQuery,async()=>actor,sig())).payload,original(pendingQuote,null,null));
 assert.equal(calls.filter(x=>x==='COMMIT').length,1);assert.equal(calls.filter(x=>x.includes('fixture_api.successor')).length,0);
 await assert.rejects(createBillingReadService(port).read({...originalQuery,cycleId:null},async()=>actor,sig()),RangeError);
});

const cycleQuery={...originalQuery,kind:'cycle-history'} as const;
test('cycle read discovers zero or one successor with incomplete and complete evidence',async()=>{
 const pendingNext={...successor.quote,outcome:{...successor.quote.outcome,status:'not-observed',draftId:null}};
 const pendingNextInvoice={...successor.invoice,outcome:{...successor.invoice.outcome,status:'not-observed',draftId:null}};
 for(const v of [{...original(null,null,null),successor:null},{...history,successor:null},{...history,successor:{quote:pendingNext,invoice:null,closure:null}},{...history,successor:{quote:successor.quote,invoice:null,closure:null}},{...history,successor:{quote:successor.quote,invoice:pendingNextInvoice,closure:null}},{...history,successor:{...successor,closure:null}},history]){
  const reader=createBillingReadService({async read(_a,q){assert.deepEqual(q,cycleQuery);return v;}});
  assert.deepEqual((await reader.read(cycleQuery,async()=>actor,sig())).payload,v);
 }
});
test('cycle read rejects missing predecessor, reused identities, foreign binding and caller cycle ID',async()=>{
 for(const v of [{...history,closure:null},{...history,successor:{...successor,quote:{...successor.quote,priorQuoteId:id(99)}}},{...history,successor:{...successor,invoice:{...successor.invoice,cycleId:id(99)}}},{...history,successor:{...successor,quote:{...successor.quote,command:{...successor.quote.command,requestId:id(6)},outcome:outcome('quote',id(6),id(12))}}},{...history,successor:{...successor,closure:{...successor.closure,payable:true}}}])assert.throws(()=>projectBillingCycleHistory(v,cycleQuery));
 await assert.rejects(createBillingReadService({async read(){throw Error('must not read');}}).read({...cycleQuery,cycleId:id(10)},async()=>actor,sig()),RangeError);
});
test('cycle fixture discovers with exact contract and skips child queries before committed parent',async()=>{
 const calls:{sql:string;params?:readonly unknown[]}[]=[];
 const pendingNext={...successor.quote,outcome:{...successor.quote.outcome,status:'not-observed',draftId:null}};
 const port=createBillingFixtureAdapter({async connect(){return {async query(sql,params){
  calls.push({sql,params});if(sql.startsWith('SELECT (session_user='))return {rows:[{value:true}]};
  const map=[['fixture_api.accounts(',refs],['fixture_api.journal_load(',quote],['fixture_api.invoice_load(',invoice],['fixture_api.cycle_load(',closure],['fixture_api.successor_discover(',pendingNext]] as const;
  for(const [key,value] of map)if(sql.includes(key))return {rows:[{value}]};
  return {rows:[]};
 },release(){}};}});
 const result=await createBillingReadService(port).read(cycleQuery,async()=>actor,sig());
 assert.deepEqual(result.payload,{...history,successor:{quote:pendingNext,invoice:null,closure:null}});
 assert.deepEqual(calls.find(x=>x.sql.includes('fixture_api.successor_discover('))?.params,[id(1),id(4),id(5)]);
 assert.equal(calls.filter(x=>x.sql.includes('fixture_api.successor_invoice_load(')||x.sql.includes('fixture_api.successor_closure_load(')).length,0);
 assert.equal(calls.filter(x=>x.sql==='COMMIT').length,1);
});
