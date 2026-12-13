import test from 'node:test';
import assert from 'node:assert/strict';
import {BILLING_COMMAND_PATH,BILLING_COMMAND_VERSION,createBillingQuoteCommandService,parseBillingQuoteOperation} from '../src/http/billing-review-command-service.ts';
import {createBillingQuoteCommandCandidate,createOriginalBillingCommandCandidate} from '../src/workers/billing-command-candidate.ts';
import {createBillingInvoiceCommandService,parseBillingInvoiceOperation} from '../src/http/billing-review-command-service.ts';
import {createBillingReadCandidate} from '../src/workers/billing-read-candidate.ts';
import {BILLING_READ_PATH} from '../src/http/billing-review-read-service.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const actor={principalId:id(2),sessionId:id(3)},scope={organizationId:id(1),...actor};
const command={kind:'quote',organizationId:id(1),accountId:id(4),contractId:id(5),requestId:id(6),additionalDatabaseGb:5,managedStorageTb:1,interval:'annual'};
const raw={kind:'reserve-quote',confirm:true,command};
const execute={...raw,kind:'execute-quote'};
const time=Date.parse('2026-12-13T00:00:00.000Z');
const detail={draftId:id(7),pricingVersion:'2026.12-standard-v1',currency:'USD',billableMembers:2,additionalDatabaseGb:5,managedStorageTb:1,interval:'annual',baseMonthlyCents:2900,additionalMembersMonthlyCents:100,databaseMonthlyCents:500,managedStorageMonthlyCents:1000,monthlyTotalCents:4500,intervalTotalCents:54000,includedDatabaseGb:1,totalDatabaseGb:6,expiresAt:'2026-12-13T00:15:00.000Z'};
const sig=()=>new AbortController().signal;
function fixture(){
 const calls:string[]=[];
 const port={async journalReserve(a:unknown,c:unknown){assert.deepEqual(a,actor);assert.deepEqual(c,command);calls.push('reserve');return 'reserved';},async journalQuote(a:unknown,c:unknown){assert.deepEqual(a,actor);assert.deepEqual(c,command);calls.push('execute');return detail;}};
 return {calls,port,service:createBillingQuoteCommandService(port,()=>time)};
}
test('strict quote command separates reservation and execution, echoes exact scope and command',async()=>{
 const f=fixture();const verify=async()=>actor;
 assert.deepEqual(await f.service.run(raw,verify,sig()),{version:BILLING_COMMAND_VERSION,kind:'reserve-quote',scope,command,payload:{status:'reserved'}});
 assert.deepEqual(f.calls,['reserve']);
 const result=await f.service.run(execute,verify,sig());assert.equal(result.kind,'execute-quote');assert.deepEqual(result.command,command);
 assert.deepEqual(result.payload,{...detail,kind:'quote',organizationId:id(1),accountId:id(4),requestId:id(6),contractVersion:'2026.12-billing-review-v1',status:'review-draft',payable:false});
 assert.deepEqual(f.calls,['reserve','execute']);
});
test('mutation rejects absent explicit confirmation, extra fields, caller actor and invoice command before port',async()=>{
 const f=fixture();
 for(const v of [{...raw,confirm:false},{...raw,principalId:id(2)},{...raw,kind:'confirm-invoice'},{...raw,command:{...command,payable:true}},{...raw,command:{kind:'confirm-invoice',organizationId:id(1),accountId:id(4),quoteId:id(7),requestId:id(8),confirm:true}}]){
  assert.throws(()=>parseBillingQuoteOperation(v),RangeError);
  await assert.rejects(f.service.run(v,async()=>actor,sig()),RangeError);
 }
 assert.deepEqual(f.calls,[]);
});
test('ambiguous mutation or changed session suppresses acknowledgment and never retries',async()=>{
 const f=fixture();let attempts=0;
 const broken=createBillingQuoteCommandService({...f.port,async journalReserve(){attempts++;throw Error('lost acknowledgment');}},()=>time);
 await assert.rejects(broken.run(raw,async()=>actor,sig()));assert.equal(attempts,1);
 let n=0;await assert.rejects(f.service.run(execute,async()=>++n===1?actor:{...actor,sessionId:id(99)},sig()));assert.deepEqual(f.calls,['execute']);
 const cancel=new AbortController();cancel.abort();await assert.rejects(f.service.run(raw,async()=>actor,cancel.signal));assert.deepEqual(f.calls,['execute']);
});
test('invalid reservation status and quote projection fail closed',async()=>{
 const f=fixture();
 const invalid=createBillingQuoteCommandService({async journalReserve(){return {status:'reserved'};},async journalQuote(){return {...detail,payable:true};}},()=>time);
 await assert.rejects(invalid.run(raw,async()=>actor,sig()));await assert.rejects(invalid.run(execute,async()=>actor,sig()));
 for(const status of ['existing-reservation','blocked']){const service=createBillingQuoteCommandService({...f.port,async journalReserve(){return status;}},()=>time);assert.deepEqual((await service.run(raw,async()=>actor,sig())).payload,{status});}
});
test('command HTTP candidate is opt-in, fixed-route, bounded and denies wrong origin, rate or auth',async()=>{
 const f=fixture();const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',port:f.port,verify:async()=>actor,limit:async()=>true,clock:()=>time};
 const req=(body:unknown=raw,headers:Record<string,string>={},path=BILLING_COMMAND_PATH)=>new Request(config.apiOrigin+path,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json',...headers},body:JSON.stringify(body)});
 assert.equal((await createBillingQuoteCommandCandidate(config)(req())).status,503);
 const h=createBillingQuoteCommandCandidate({...config,candidateReviewed:true});
 assert.equal((await h(req(raw,{origin:'https://other.test'}))).status,403);
 assert.equal((await h(req(raw,{authorization:'invalid'}))).status,401);
 assert.equal((await h(req(raw,{'content-length':'1025'}))).status,413);
 assert.equal((await h(req(raw,{},'/api/v1/billing/review/read'))).status,503);
 assert.equal((await h(req({...raw,confirm:false}))).status,400);
 assert.equal((await createBillingQuoteCommandCandidate({...config,candidateReviewed:true,limit:async()=>false})(req())).status,429);
 assert.deepEqual(f.calls,[]);
 const out=await h(req());assert.equal(out.status,200);assert.equal(out.headers.get('cache-control'),'private, no-store');assert.deepEqual((await out.json()).payload,{status:'reserved'});
});

test('separate read and command candidates recover lost acknowledgment without implicit writes',async()=>{
 let reserved=false,committed=false,reservations=0,executions=0,reads=0;
 const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',candidateReviewed:true,verify:async()=>actor,limit:async()=>true};
 const mutations=createBillingQuoteCommandCandidate({...config,clock:()=>time,port:{
  async journalReserve(){reservations++;if(reserved)return 'existing-reservation';reserved=true;throw Error('lost reservation acknowledgment');},
  async journalQuote(){executions++;if(!reserved)throw Error('missing reservation');committed=true;throw Error('lost quote acknowledgment');}
 }});
 const read=createBillingReadCandidate({...config,port:{async read(){reads++;return {references:[{accountId:command.accountId,contractId:command.contractId,pricingVersion:'2026.12-standard-v1'}],quote:reserved?{command,outcome:{kind:'quote',organizationId:command.organizationId,accountId:command.accountId,requestId:command.requestId,status:committed?'committed-review-draft':'not-observed',draftId:committed?detail.draftId:null,payable:false}}:null,invoice:null,closure:null,successor:null};}}});
 const post=(path:string,body:unknown)=>new Request(config.apiOrigin+path,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json'},body:JSON.stringify(body)});
 const refresh=async()=>{const r=await read(post(BILLING_READ_PATH,{kind:'cycle-history',organizationId:command.organizationId,accountId:command.accountId,contractId:command.contractId}));assert.equal(r.status,200);return (await r.json()).payload;};
 assert.equal((await refresh()).quote,null);
 assert.equal((await mutations(post(BILLING_COMMAND_PATH,raw))).status,503);
 const pending=await refresh();assert.deepEqual(pending.quote.command,command);assert.equal(pending.quote.outcome.status,'not-observed');assert.equal(executions,0);
 assert.equal((await mutations(post(BILLING_COMMAND_PATH,execute))).status,503);
 const history=await refresh();assert.equal(history.quote.outcome.draftId,detail.draftId);assert.equal(history.quote.outcome.payable,false);
 assert.equal(reservations,1);assert.equal(executions,1);assert.equal(reads,3);
});

const invoiceCommand={kind:'confirm-invoice',organizationId:command.organizationId,accountId:command.accountId,quoteId:detail.draftId,requestId:'00000000-0000-4000-8000-000000000098',confirm:true} as const;
const invoiceOp=(kind:'reserve-invoice'|'execute-invoice',cmd:unknown=invoiceCommand)=>({kind,confirm:true,command:cmd});
test('invoice command service admits only explicit exact invoice operations and returns nonpayable receipt',async()=>{
 const calls:string[]=[];
 const port={async invoiceReserve(a:unknown,c:unknown){assert.deepEqual(a,actor);assert.deepEqual(c,invoiceCommand);calls.push('reserve');return 'reserved';},async journalInvoice(a:unknown,c:unknown){assert.deepEqual(a,actor);assert.deepEqual(c,invoiceCommand);calls.push('execute');return {draftId:'00000000-0000-4000-8000-000000000099'};}};
 const service=createBillingInvoiceCommandService(port,()=>time);
 const signal=new AbortController().signal;
 for(const bad of [{...invoiceOp('reserve-invoice'),confirm:false},invoiceOp('execute-invoice',{...invoiceCommand,confirm:false}),invoiceOp('reserve-invoice',command),invoiceOp('reserve-invoice',{...invoiceCommand,payable:true}),invoiceOp('reserve-invoice',{...invoiceCommand,requestId:invoiceCommand.quoteId})]){
  assert.throws(()=>parseBillingInvoiceOperation(bad));await assert.rejects(service.run(bad,async()=>actor,signal));
 }
 assert.equal(calls.length,0);
 assert.deepEqual((await service.run(invoiceOp('reserve-invoice'),async()=>actor,signal)).payload,{status:'reserved'});
 const result=await service.run(invoiceOp('execute-invoice'),async()=>actor,signal);
 assert.equal(result.kind,'execute-invoice');assert.deepEqual(result.command,invoiceCommand);
 assert.deepEqual(result.payload,{contractVersion:'2026.12-billing-review-v1',kind:'confirm-invoice',organizationId:invoiceCommand.organizationId,accountId:invoiceCommand.accountId,requestId:invoiceCommand.requestId,draftId:'00000000-0000-4000-8000-000000000099',status:'review-draft',payable:false});
 assert.deepEqual(calls,['reserve','execute']);
});
test('combined original command candidate is default-disabled and does not dispatch on failed verification or lost acknowledgment',async()=>{
 let reserve=0,executeCount=0,quotes=0;
 const port={async journalReserve(){quotes++;return 'reserved';},async journalQuote(){quotes++;return detail;},async invoiceReserve(){reserve++;throw Error('lost acknowledgment');},async journalInvoice(){executeCount++;return {draftId:detail.draftId};}};
 const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',verify:async()=>actor,limit:async()=>true,port,clock:()=>time};
 const post=(body:unknown)=>new Request(config.apiOrigin+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json'},body:JSON.stringify(body)});
 assert.equal((await createOriginalBillingCommandCandidate(config)(post(invoiceOp('reserve-invoice')))).status,503);
 const run=createOriginalBillingCommandCandidate({...config,candidateReviewed:true});
 assert.equal((await run(post(invoiceOp('reserve-invoice')))).status,503);
 assert.equal(reserve,1);assert.equal(executeCount,0);assert.equal(quotes,0);
 assert.equal((await run(post({...invoiceOp('execute-invoice'),confirm:false}))).status,400);
 assert.equal(executeCount,0);
 let verifications=0;
 const stale=createOriginalBillingCommandCandidate({...config,candidateReviewed:true,verify:async()=>++verifications===1?actor:{...actor,sessionId:'00000000-0000-4000-8000-000000000099'}});
 assert.equal((await stale(post(invoiceOp('execute-invoice')))).status,503);assert.equal(executeCount,0);
});

test('invoice HTTP handoff recovers exact pending and committed evidence after uncertain responses without mutation from reads',async()=>{
 let reserved=false,committed=false,reservations=0,executions=0,reads=0;
 const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',candidateReviewed:true,verify:async()=>actor,limit:async()=>true};
 const quoteOutcome={kind:'quote',organizationId:command.organizationId,accountId:command.accountId,requestId:command.requestId,status:'committed-review-draft',draftId:detail.draftId,payable:false};
 const invoiceId='00000000-0000-4000-8000-000000000099';
 const mutations=createOriginalBillingCommandCandidate({...config,clock:()=>time,port:{
  async journalReserve(){throw Error('unexpected quote command');},async journalQuote(){throw Error('unexpected quote command');},
  async invoiceReserve(_actor,cmd){assert.deepEqual(cmd,invoiceCommand);reservations++;reserved=true;throw Error('lost reservation acknowledgment');},
  async journalInvoice(_actor,cmd){assert.deepEqual(cmd,invoiceCommand);executions++;assert.ok(reserved);committed=true;throw Error('lost execution acknowledgment');}
 }});
 const read=createBillingReadCandidate({...config,port:{async read(){reads++;return {references:[{accountId:command.accountId,contractId:command.contractId,pricingVersion:'2026.12-standard-v1'}],quote:{command,outcome:quoteOutcome},invoice:reserved?{contractId:command.contractId,command:invoiceCommand,outcome:{kind:'confirm-invoice',organizationId:command.organizationId,accountId:command.accountId,requestId:invoiceCommand.requestId,status:committed?'committed-review-draft':'not-observed',draftId:committed?invoiceId:null,payable:false}}:null,closure:null,successor:null};}}});
 const post=(path:string,body:unknown)=>new Request(config.apiOrigin+path,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json'},body:JSON.stringify(body)});
 const refresh=async()=>{const r=await read(post(BILLING_READ_PATH,{kind:'cycle-history',organizationId:command.organizationId,accountId:command.accountId,contractId:command.contractId}));assert.equal(r.status,200);return (await r.json()).payload;};
 assert.equal((await refresh()).invoice,null);
 assert.equal((await mutations(post(BILLING_COMMAND_PATH,invoiceOp('reserve-invoice')))).status,503);
 const pending=await refresh();assert.deepEqual(pending.invoice.command,invoiceCommand);assert.equal(pending.invoice.outcome.status,'not-observed');assert.equal(executions,0);
 assert.equal((await mutations(post(BILLING_COMMAND_PATH,invoiceOp('execute-invoice')))).status,503);
 const committedHistory=await refresh();assert.equal(committedHistory.invoice.outcome.draftId,invoiceId);assert.equal(committedHistory.invoice.outcome.payable,false);
 assert.equal(reservations,1);assert.equal(executions,1);assert.equal(reads,3);
});

import {createBillingClosureCommandService,parseBillingClosureOperation} from '../src/http/billing-review-command-service.ts';
import {createOriginalLifecycleCommandCandidate} from '../src/workers/billing-command-candidate.ts';
const closeCommand={organizationId:invoiceCommand.organizationId,accountId:invoiceCommand.accountId,quoteId:invoiceCommand.quoteId,invoiceId:'00000000-0000-4000-8000-000000000099'};
const closureOp={kind:'close-original-cycle',confirm:true,command:closeCommand};
test('closure command strictly validates explicit exact identifiers and returns acknowledgment only',async()=>{
 let count=0;
 const service=createBillingClosureCommandService({async closeCycle(a,org,account,q,i,confirm){count++;assert.deepEqual(a,actor);assert.deepEqual({organizationId:org,accountId:account,quoteId:q,invoiceId:i},closeCommand);assert.equal(confirm,true);return count===1?'closed':'already-closed';}});
 const sig=new AbortController().signal;
 for(const bad of [{...closureOp,confirm:false},{...closureOp,command:{...closeCommand,payable:false}},{...closureOp,command:{...closeCommand,invoiceId:closeCommand.quoteId}},{...closureOp,command:{...closeCommand,cycleId:closeCommand.quoteId}}]){assert.throws(()=>parseBillingClosureOperation(bad));await assert.rejects(service.run(bad,async()=>actor,sig));}
 assert.equal(count,0);
 const first=await service.run(closureOp,async()=>actor,sig);assert.deepEqual(first.command,closeCommand);assert.deepEqual(first.payload,{status:'closed',payable:false});
 assert.deepEqual((await service.run(closureOp,async()=>actor,sig)).payload,{status:'already-closed',payable:false});
});
test('closure command rejects unknown result, cancelled signal and changed verified session without retry',async()=>{
 let calls=0;const service=createBillingClosureCommandService({async closeCycle(){calls++;return 'closed';}});
 const stop=new AbortController();stop.abort();await assert.rejects(service.run(closureOp,async()=>actor,stop.signal));assert.equal(calls,0);
 let n=0;await assert.rejects(service.run(closureOp,async()=>++n===1?actor:{...actor,sessionId:closeCommand.invoiceId},new AbortController().signal));assert.equal(calls,1);
 const invalid=createBillingClosureCommandService({async closeCycle(){return 'paid';}});await assert.rejects(invalid.run(closureOp,async()=>actor,new AbortController().signal));
});
test('original lifecycle HTTP candidate requires opt-in, does not infer success or allow implicit successor',async()=>{
 let calls=0;
 const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',verify:async()=>actor,limit:async()=>true,port:{async journalReserve(){throw Error('unexpected');},async journalQuote(){throw Error('unexpected');},async invoiceReserve(){throw Error('unexpected');},async journalInvoice(){throw Error('unexpected');},async closeCycle(){calls++;throw Error('lost acknowledgment');}}};
 const post=(body:unknown)=>new Request(config.apiOrigin+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json'},body:JSON.stringify(body)});
 assert.equal((await createOriginalLifecycleCommandCandidate(config)(post(closureOp))).status,503);assert.equal(calls,0);
 const run=createOriginalLifecycleCommandCandidate({...config,candidateReviewed:true});
 assert.equal((await run(post({...closureOp,kind:'reserve-successor'}))).status,400);assert.equal(calls,0);
 assert.equal((await run(post(closureOp))).status,503);assert.equal(calls,1);
});

import {createSuccessorQuoteCommandService,parseSuccessorQuoteOperation} from '../src/http/billing-review-command-service.ts';
import {createBillingLifecycleCommandCandidate} from '../src/workers/billing-command-candidate.ts';
const successorCycleId='00000000-0000-4000-8000-000000000088';
const successorReserveOp={kind:'reserve-successor-quote',confirm:true,cycleId:successorCycleId,priorQuoteId:closeCommand.quoteId,priorInvoiceId:closeCommand.invoiceId,command};
const successorExecuteOp={kind:'execute-successor-quote',confirm:true,cycleId:successorCycleId,command};
test('successor quote operation binds exact predecessor and cycle and separates reserve from execute',async()=>{
 const calls:string[]=[];
 const service=createSuccessorQuoteCommandService({async successorReserve(a,cycle,q,i,c,confirm){assert.deepEqual(a,actor);assert.equal(cycle,successorCycleId);assert.equal(q,closeCommand.quoteId);assert.equal(i,closeCommand.invoiceId);assert.deepEqual(c,command);assert.equal(confirm,true);calls.push('reserve');return 'reserved';},async successorQuote(a,cycle,c){assert.deepEqual(a,actor);assert.equal(cycle,successorCycleId);assert.deepEqual(c,command);calls.push('execute');return detail;}},()=>time);
 const signal=new AbortController().signal;
 for(const bad of [{...successorReserveOp,confirm:false},{...successorReserveOp,priorInvoiceId:closeCommand.quoteId},{...successorExecuteOp,priorQuoteId:closeCommand.quoteId},{...successorReserveOp,cycleId:command.requestId},{...successorExecuteOp,command:invoiceCommand}]){assert.throws(()=>parseSuccessorQuoteOperation(bad));await assert.rejects(service.run(bad,async()=>actor,signal));}
 assert.equal(calls.length,0);
 const ack=await service.run(successorReserveOp,async()=>actor,signal);assert.equal(ack.cycleId,successorCycleId);assert.deepEqual(ack.payload,{status:'reserved'});assert.deepEqual(calls,['reserve']);
 const q=await service.run(successorExecuteOp,async()=>actor,signal);assert.equal(q.cycleId,successorCycleId);assert.deepEqual(q.command,command);assert.equal((q.payload as {payable:boolean}).payable,false);assert.deepEqual(calls,['reserve','execute']);
});
test('successor lifecycle candidate is opt-in and lost acknowledgment never triggers execution',async()=>{
 let reservations=0,executions=0;
 const port={async journalReserve(){throw Error('unexpected');},async journalQuote(){throw Error('unexpected');},async invoiceReserve(){throw Error('unexpected');},async journalInvoice(){throw Error('unexpected');},async closeCycle(){throw Error('unexpected');},async successorReserve(){reservations++;throw Error('lost acknowledgment');},async successorQuote(){executions++;return detail;}};
 const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',verify:async()=>actor,limit:async()=>true,port,clock:()=>time};
 const post=(body:unknown)=>new Request(config.apiOrigin+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json'},body:JSON.stringify(body)});
 assert.equal((await createBillingLifecycleCommandCandidate(config)(post(successorReserveOp))).status,503);assert.equal(reservations,0);
 const run=createBillingLifecycleCommandCandidate({...config,candidateReviewed:true});
 assert.equal((await run(post(successorReserveOp))).status,503);assert.equal(reservations,1);assert.equal(executions,0);
 assert.equal((await run(post({...successorExecuteOp,confirm:false}))).status,400);assert.equal(executions,0);
});

import {createSuccessorInvoiceCommandService,parseSuccessorInvoiceOperation} from '../src/http/billing-review-command-service.ts';
import {createBillingInvoiceLifecycleCommandCandidate} from '../src/workers/billing-command-candidate.ts';
const successorInvoiceReserveOp={kind:'reserve-successor-invoice',confirm:true,cycleId:successorCycleId,command:invoiceCommand};
const successorInvoiceExecuteOp={...successorInvoiceReserveOp,kind:'execute-successor-invoice'};
test('successor invoice command validates exact cycle and separates confirmed reserve from execute',async()=>{
 const calls:string[]=[];
 const service=createSuccessorInvoiceCommandService({async successorInvoiceReserve(a,cycle,c){assert.deepEqual(a,actor);assert.equal(cycle,successorCycleId);assert.deepEqual(c,invoiceCommand);calls.push('reserve');return 'reserved';},async successorInvoice(a,cycle,c){assert.deepEqual(a,actor);assert.equal(cycle,successorCycleId);assert.deepEqual(c,invoiceCommand);calls.push('execute');return {draftId:closeCommand.invoiceId};}},()=>time);
 const signal=new AbortController().signal;
 for(const bad of [{...successorInvoiceReserveOp,confirm:false},{...successorInvoiceExecuteOp,cycleId:invoiceCommand.requestId},{...successorInvoiceReserveOp,command:{...invoiceCommand,confirm:false}},{...successorInvoiceExecuteOp,command},{...successorInvoiceReserveOp,priorQuoteId:closeCommand.quoteId}]){assert.throws(()=>parseSuccessorInvoiceOperation(bad));await assert.rejects(service.run(bad,async()=>actor,signal));}
 assert.equal(calls.length,0);
 const ack=await service.run(successorInvoiceReserveOp,async()=>actor,signal);assert.equal(ack.cycleId,successorCycleId);assert.deepEqual(ack.payload,{status:'reserved'});assert.deepEqual(calls,['reserve']);
 const receipt=await service.run(successorInvoiceExecuteOp,async()=>actor,signal);assert.equal(receipt.cycleId,successorCycleId);assert.deepEqual(receipt.command,invoiceCommand);assert.equal((receipt.payload as {payable:boolean}).payable,false);assert.deepEqual(calls,['reserve','execute']);
});
test('successor invoice candidate rejects disabled or unconfirmed commands and does not retry unknown acknowledgment',async()=>{
 let reservations=0,executions=0;
 const port={async journalReserve(){throw Error('unexpected');},async journalQuote(){throw Error('unexpected');},async invoiceReserve(){throw Error('unexpected');},async journalInvoice(){throw Error('unexpected');},async closeCycle(){throw Error('unexpected');},async successorReserve(){throw Error('unexpected');},async successorQuote(){throw Error('unexpected');},async successorInvoiceReserve(){reservations++;throw Error('lost acknowledgment');},async successorInvoice(){executions++;return {draftId:closeCommand.invoiceId};}};
 const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',verify:async()=>actor,limit:async()=>true,port,clock:()=>time};
 const post=(body:unknown)=>new Request(config.apiOrigin+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json'},body:JSON.stringify(body)});
 assert.equal((await createBillingInvoiceLifecycleCommandCandidate(config)(post(successorInvoiceReserveOp))).status,503);assert.equal(reservations,0);
 const run=createBillingInvoiceLifecycleCommandCandidate({...config,candidateReviewed:true});
 assert.equal((await run(post(successorInvoiceReserveOp))).status,503);assert.equal(reservations,1);assert.equal(executions,0);
 assert.equal((await run(post({...successorInvoiceExecuteOp,confirm:false}))).status,400);assert.equal(executions,0);
});

import {createSuccessorClosureCommandService,parseSuccessorClosureOperation} from '../src/http/billing-review-command-service.ts';
import {createCompleteBillingLifecycleCommandCandidate} from '../src/workers/billing-command-candidate.ts';
const successorCloseOp={kind:'close-successor-cycle',confirm:true,cycleId:successorCycleId,command:closeCommand};
test('successor closure requires exact distinct cycle and drafts, returns nonpayable acknowledgment only',async()=>{
 let calls=0;
 const service=createSuccessorClosureCommandService({async successorClose(a,org,account,cycle,q,i,confirm){calls++;assert.deepEqual(a,actor);assert.equal(cycle,successorCycleId);assert.deepEqual({organizationId:org,accountId:account,quoteId:q,invoiceId:i},closeCommand);assert.equal(confirm,true);return calls===1?'closed':'already-closed';}});
 const signal=new AbortController().signal;
 for(const bad of [{...successorCloseOp,confirm:false},{...successorCloseOp,cycleId:closeCommand.quoteId},{...successorCloseOp,command:{...closeCommand,invoiceId:closeCommand.quoteId}},{...successorCloseOp,priorQuoteId:closeCommand.quoteId}]){assert.throws(()=>parseSuccessorClosureOperation(bad));await assert.rejects(service.run(bad,async()=>actor,signal));}
 assert.equal(calls,0);
 const ack=await service.run(successorCloseOp,async()=>actor,signal);assert.equal(ack.cycleId,successorCycleId);assert.deepEqual(ack.payload,{status:'closed',payable:false});assert.deepEqual((await service.run(successorCloseOp,async()=>actor,signal)).payload,{status:'already-closed',payable:false});
});
test('complete candidate remains opt-in; closure uncertainty does not dispatch any other command',async()=>{
 let calls=0;const unexpected=async()=>{throw Error('unexpected');};
 const port={journalReserve:unexpected,journalQuote:unexpected,invoiceReserve:unexpected,journalInvoice:unexpected,closeCycle:unexpected,successorReserve:unexpected,successorQuote:unexpected,successorInvoiceReserve:unexpected,successorInvoice:unexpected,async successorClose(){calls++;throw Error('lost acknowledgment');}};
 const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',verify:async()=>actor,limit:async()=>true,port};
 const post=(body:unknown)=>new Request(config.apiOrigin+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json'},body:JSON.stringify(body)});
 assert.equal((await createCompleteBillingLifecycleCommandCandidate(config)(post(successorCloseOp))).status,503);assert.equal(calls,0);
 const run=createCompleteBillingLifecycleCommandCandidate({...config,candidateReviewed:true});
 assert.equal((await run(post({...successorCloseOp,confirm:false}))).status,400);assert.equal(calls,0);
 assert.equal((await run(post(successorCloseOp))).status,503);assert.equal(calls,1);
});

import {createCombinedBillingReviewCandidate} from '../src/workers/billing-combined-candidate.ts';
function combinedFixture(){
 const f=fixture(),unexpected=async()=>{throw Error('unexpected');};
 const port={...f.port,async read(){return [{accountId:id(4),contractId:id(5),pricingVersion:'2026.12-standard-v1'}];},invoiceReserve:unexpected,journalInvoice:unexpected,closeCycle:unexpected,successorReserve:unexpected,successorQuote:unexpected,successorInvoiceReserve:unexpected,successorInvoice:unexpected,successorClose:unexpected};
 const config={apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',verify:async()=>actor,limit:async()=>true,port,clock:()=>time};
 const post=(path:string,body:unknown,signal?:AbortSignal)=>new Request(config.apiOrigin+path,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:config.frontendOrigin,'content-type':'application/json'},body:JSON.stringify(body),signal});
 return {f,config,post};
}
test('combined billing candidate shares explicit admission and exact read/command routing',async()=>{
 const {f,config,post}=combinedFixture(),discovery={kind:'discover',organizationId:id(1)};
 const disabled=createCombinedBillingReviewCandidate(config);
 assert.equal((await disabled(post(BILLING_READ_PATH,discovery))).status,503);
 assert.equal((await disabled(post(BILLING_COMMAND_PATH,raw))).status,503);
 const run=createCombinedBillingReviewCandidate({...config,candidateReviewed:true});
 assert.equal((await run(post('/api/v1/billing/review/other',raw))).status,503);
 assert.equal((await run(post(BILLING_READ_PATH,raw))).status,400);
 assert.equal((await run(post(BILLING_COMMAND_PATH,discovery))).status,400);
 assert.equal((await run(post(BILLING_READ_PATH,discovery))).status,200);
 assert.equal((await run(post(BILLING_COMMAND_PATH,raw))).status,200);
 assert.deepEqual(f.calls,['reserve']);
});
test('combined admission pins immutable verified identity before body and rejects late identity changes',async()=>{
 const {f,config,post}=combinedFixture();
 let checks=0;const mutable={...actor};
 const run=createCombinedBillingReviewCandidate({...config,candidateReviewed:true,verify:async()=>{if(++checks===2)mutable.sessionId=id(99);return mutable;}});
 assert.equal((await run(post(BILLING_COMMAND_PATH,raw))).status,503);assert.deepEqual(f.calls,[]);
 checks=0;
 const malformed=createCombinedBillingReviewCandidate({...config,candidateReviewed:true,verify:async()=>({principalId:'invalid',sessionId:actor.sessionId})});
 assert.equal((await malformed(post(BILLING_COMMAND_PATH,raw))).status,503);assert.deepEqual(f.calls,[]);
});
test('combined admission caps read and command together and retains capacity until cancelled work settles',async()=>{
 const {config,post}=combinedFixture();
 let started=0,release!:()=>void;
 const held=new Promise<void>(r=>{release=r;});
 let allStarted!:()=>void;const ready=new Promise<void>(r=>{allStarted=r;});
 const run=createCombinedBillingReviewCandidate({...config,candidateReviewed:true,limit:async()=>{if(++started===8)allStarted();await held;return true;}});
 const controllers=Array.from({length:8},()=>new AbortController());
 const calls=controllers.map((c,i)=>run(post(i%2?BILLING_COMMAND_PATH:BILLING_READ_PATH,i%2?raw:{kind:'discover',organizationId:id(1)},c.signal)));
 await ready;
 assert.equal((await run(post(BILLING_COMMAND_PATH,raw))).status,429);
 controllers[0].abort();assert.equal((await calls[0]).status,503);
 assert.equal((await run(post(BILLING_READ_PATH,{kind:'discover',organizationId:id(1)}))).status,429);
 release();await Promise.all(calls);
 assert.equal((await run(post(BILLING_READ_PATH,{kind:'discover',organizationId:id(1)}))).status,200);
});

import {createHostedBillingTransactionPort,HOSTED_BILLING_TRANSACTION_VERSION,type HostedBillingTransactionRequest} from '../src/http/billing-hosted-transaction-port.ts';
test('hosted transaction port defaults disabled and uses exact operation mapping for all lifecycle methods',async()=>{
 const seen:HostedBillingTransactionRequest[]=[];
 const executor={async invoke(request:HostedBillingTransactionRequest){
  seen.push(request);
  assert.equal(request.version,HOSTED_BILLING_TRANSACTION_VERSION);assert.deepEqual(request.actor,actor);assert.ok(Object.isFrozen(request.actor));
  const op=request.operation;
  const result=op.kind==='read'?[{accountId:id(4),contractId:id(5),pricingVersion:'2026.12-standard-v1'}]:op.operation.kind.startsWith('reserve-')?'reserved':op.operation.kind.startsWith('close-')?'closed':'command' in op.operation&&'kind' in op.operation.command&&op.operation.command.kind==='quote'?detail:{draftId:id(80)};
  return {...request,result};
 }};
 const disabled=createHostedBillingTransactionPort({executor,clock:()=>time});
 await assert.rejects(disabled.read(actor,{kind:'discover',organizationId:id(1)},sig()));assert.equal(seen.length,0);
 const port=createHostedBillingTransactionPort({executor,transactionReviewed:true,clock:()=>time});
 const q={...command,kind:'quote',interval:'annual'} as const;
 assert.deepEqual(await port.read(actor,{kind:'discover',organizationId:id(1)},sig()),[{accountId:id(4),contractId:id(5),pricingVersion:'2026.12-standard-v1'}]);
 assert.equal(await port.journalReserve(actor,q,sig()),'reserved');
 assert.deepEqual(await port.journalQuote(actor,q,sig()),detail);
 assert.equal(await port.invoiceReserve(actor,invoiceCommand,sig()),'reserved');
 assert.deepEqual(await port.journalInvoice(actor,invoiceCommand,sig()),{draftId:id(80)});
 assert.equal(await port.closeCycle(actor,closeCommand.organizationId,closeCommand.accountId,closeCommand.quoteId,closeCommand.invoiceId,true,sig()),'closed');
 assert.equal(await port.successorReserve(actor,successorCycleId,closeCommand.quoteId,closeCommand.invoiceId,q,true,sig()),'reserved');
 assert.deepEqual(await port.successorQuote(actor,successorCycleId,q,sig()),detail);
 assert.equal(await port.successorInvoiceReserve(actor,successorCycleId,invoiceCommand,sig()),'reserved');
 assert.deepEqual(await port.successorInvoice(actor,successorCycleId,invoiceCommand,sig()),{draftId:id(80)});
 assert.equal(await port.successorClose(actor,closeCommand.organizationId,closeCommand.accountId,successorCycleId,closeCommand.quoteId,closeCommand.invoiceId,true,sig()),'closed');
 assert.deepEqual(seen.map(r=>r.operation.kind==='read'?r.operation.request.kind:r.operation.operation.kind),['discover','reserve-quote','execute-quote','reserve-invoice','execute-invoice','close-original-cycle','reserve-successor-quote','execute-successor-quote','reserve-successor-invoice','execute-successor-invoice','close-successor-cycle']);
});
test('hosted transaction port rejects substituted actor, operation, version and untrusted result without retries',async()=>{
 const q={...command,kind:'quote',interval:'annual'} as const;
 for(const patch of [{actor:{...actor,sessionId:id(99)}},{version:'wrong'},{operation:{kind:'read',request:{kind:'discover',organizationId:id(1)}}},{result:'paid'},{extra:true}]){
  let calls=0;const port=createHostedBillingTransactionPort({transactionReviewed:true,executor:{async invoke(request){calls++;return {...request,result:'reserved',...patch};}}});
  await assert.rejects(port.journalReserve(actor,q,sig()));assert.equal(calls,1);
 }
 let calls=0;const port=createHostedBillingTransactionPort({transactionReviewed:true,clock:()=>time,executor:{async invoke(request){calls++;return {...request,result:{...detail,payable:true}};}}});
 await assert.rejects(port.journalQuote(actor,q,sig()));assert.equal(calls,1);
});
test('hosted transaction port never retries uncertain commit and ignores late cancelled acknowledgement',async()=>{
 const q={...command,kind:'quote',interval:'annual'} as const;let calls=0;
 const port=createHostedBillingTransactionPort({transactionReviewed:true,executor:{async invoke(){calls++;throw Error('unknown commit');}}});
 await assert.rejects(port.journalReserve(actor,q,sig()));assert.equal(calls,1);
 const c=new AbortController();
 const cancelled=createHostedBillingTransactionPort({transactionReviewed:true,executor:{async invoke(request){calls++;c.abort();return {...request,result:'reserved'};}}});
 await assert.rejects(cancelled.journalReserve(actor,q,c.signal));assert.equal(calls,2);
 await assert.rejects(cancelled.journalReserve(actor,q,c.signal));assert.equal(calls,2);
});

import {createBillingHostedRpcExecutor,BILLING_HOSTED_RPC} from '../src/http/billing-hosted-rpc-executor.ts';
function hostedRpcFixture(){
 const calls:{url:unknown;init?:RequestInit}[]=[];
 const q={...command,kind:'quote',interval:'annual'} as const;
 const op={kind:'command',operation:{kind:'reserve-quote',confirm:true,command:q}} as const;
 const reply={version:HOSTED_BILLING_TRANSACTION_VERSION,actor,operation:op,result:'reserved'};
 const config={project:'https://fixture.supabase.co',publishableKey:'sb_publishable_fixture',authorization:'Bearer a.b.c',actor,signal:sig(),verify:async(token:string)=>{assert.equal(token,'a.b.c');return actor;},http:async(url:RequestInfo|URL,init?:RequestInit)=>{calls.push({url,init});return Response.json(reply);}};
 return {config,calls,q,reply};
}
test('request-owned hosted RPC uses only fixed endpoint, caller token and canonical operation without actor authority',async()=>{
 const {config,calls,q,reply}=hostedRpcFixture();
 const disabled=createHostedBillingTransactionPort({transactionReviewed:true,executor:createBillingHostedRpcExecutor(config)});
 await assert.rejects(disabled.journalReserve(actor,q,sig()));assert.equal(calls.length,0);
 const port=createHostedBillingTransactionPort({transactionReviewed:true,executor:createBillingHostedRpcExecutor({...config,rpcReviewed:true})});
 assert.equal(await port.journalReserve(actor,q,sig()),'reserved');
 await assert.rejects(port.journalReserve(actor,q,sig()));assert.equal(calls.length,1);
 const {url,init}=calls[0];
 assert.equal(url,config.project+'/rest/v1/rpc/'+BILLING_HOSTED_RPC);
 assert.equal(init?.method,'POST');assert.equal(init?.redirect,'error');assert.equal(init?.credentials,'omit');assert.equal(init?.cache,'no-store');
 assert.equal(new Headers(init?.headers).get('authorization'),config.authorization);assert.equal(new Headers(init?.headers).get('apikey'),config.publishableKey);
 assert.deepEqual(JSON.parse(String(init?.body)),{p_version:reply.version,p_operation:reply.operation});
});
test('hosted RPC rejects invalid origins, elevated keys and actor substitution before outbound call',async()=>{
 const {config,calls,q}=hostedRpcFixture();
 for(const patch of [{project:'http://fixture.supabase.co'},{project:'https://fixture.supabase.co/other'},{publishableKey:'sb_secret_fixture'},{authorization:'Bearer invalid'}])assert.throws(()=>createBillingHostedRpcExecutor({...config,...patch,rpcReviewed:true}));
 const port=createHostedBillingTransactionPort({transactionReviewed:true,executor:createBillingHostedRpcExecutor({...config,rpcReviewed:true})});
 await assert.rejects(port.journalReserve({...actor,sessionId:id(99)},q,sig()));assert.equal(calls.length,0);
 const changed=createHostedBillingTransactionPort({transactionReviewed:true,executor:createBillingHostedRpcExecutor({...config,rpcReviewed:true,verify:async()=>({...actor,sessionId:id(99)})})});
 await assert.rejects(changed.journalReserve(actor,q,sig()));assert.equal(calls.length,0);
});
test('hosted RPC rejects late revocation, redirect, oversized result and uncertain response without repeat',async()=>{
 const {config,q,reply}=hostedRpcFixture();
 let verifies=0,calls=0;
 const changed=createHostedBillingTransactionPort({transactionReviewed:true,executor:createBillingHostedRpcExecutor({...config,rpcReviewed:true,verify:async()=>++verifies===1?actor:{...actor,sessionId:id(99)},http:async()=>{calls++;return Response.json(reply);}})});
 await assert.rejects(changed.journalReserve(actor,q,sig()));await assert.rejects(changed.journalReserve(actor,q,sig()));assert.equal(calls,1);
 for(const respond of [()=>new Response(null,{status:307,headers:{location:'https://other.invalid'}}),()=>new Response('x'.repeat(65537),{headers:{'content-type':'application/json'}}),()=>new Response('{}',{headers:{'content-type':'application/json','content-encoding':'gzip'}}),()=>{throw Error('unknown acknowledgment');}]){
  let sent=0;const port=createHostedBillingTransactionPort({transactionReviewed:true,executor:createBillingHostedRpcExecutor({...config,rpcReviewed:true,http:async()=>{sent++;return respond();}})});
  await assert.rejects(port.journalReserve(actor,q,sig()));await assert.rejects(port.journalReserve(actor,q,sig()));assert.equal(sent,1);
 }
});

import {createDistributedBillingReviewCandidate} from '../src/workers/billing-combined-candidate.ts';
import {createBillingDistributedAdmission,parseBillingRateRequest,BILLING_RATE_VERSION,type BillingRateRequest} from '../src/workers/billing-distributed-admission.ts';
test('distributed billing admission shares principal allowance across candidate instances and session changes',async()=>{
 const {f,config,post}=combinedFixture(),seen:BillingRateRequest[]=[];
 const consumed=new Map<string,number>();
 const provider={async consume(request:BillingRateRequest){
  seen.push(request);const n=consumed.get(request.principalId)??0;consumed.set(request.principalId,n+1);
  return {...request,status:n<2?'admitted':'limited'};
 }};
 const distributed=createBillingDistributedAdmission({provider,reviewed:true});
 const one=createDistributedBillingReviewCandidate({...config,distributed,candidateReviewed:true});
 const two=createDistributedBillingReviewCandidate({...config,distributed,candidateReviewed:true,verify:async()=>({...actor,sessionId:id(99)})});
 const discovery={kind:'discover',organizationId:id(1)};
 assert.equal((await one(post(BILLING_COMMAND_PATH,raw))).status,200);
 assert.equal((await two(post(BILLING_READ_PATH,discovery))).status,200);
 assert.equal((await one(post(BILLING_READ_PATH,discovery))).status,429);
 assert.deepEqual(seen,[{version:BILLING_RATE_VERSION,principalId:actor.principalId,lane:'command'},{version:BILLING_RATE_VERSION,principalId:actor.principalId,lane:'read'},{version:BILLING_RATE_VERSION,principalId:actor.principalId,lane:'read'}]);
 assert.deepEqual(f.calls,['reserve']);
 assert.ok(seen.every(Object.isFrozen));
});
test('distributed billing candidate rejects unavailable, disabled or substituted admission before business operation',async()=>{
 const {f,config,post}=combinedFixture();let calls=0;
 assert.throws(()=>createDistributedBillingReviewCandidate({...config,distributed:undefined!,candidateReviewed:true}));
 const provider={async consume(request:BillingRateRequest){calls++;return {...request,status:'admitted'};}};
 const disabled=createDistributedBillingReviewCandidate({...config,candidateReviewed:true,distributed:createBillingDistributedAdmission({provider})});
 assert.equal((await disabled(post(BILLING_COMMAND_PATH,raw))).status,503);assert.equal(calls,0);
 for(const patch of [{principalId:id(99)},{lane:'read'},{version:'invalid'},{status:'unknown'},{extra:true}]){
  const run=createDistributedBillingReviewCandidate({...config,candidateReviewed:true,distributed:createBillingDistributedAdmission({reviewed:true,provider:{async consume(request){calls++;return {...request,status:'admitted',...patch};}}})});
  assert.equal((await run(post(BILLING_COMMAND_PATH,raw))).status,503);
 }
 const failed=createDistributedBillingReviewCandidate({...config,candidateReviewed:true,distributed:createBillingDistributedAdmission({reviewed:true,provider:{async consume(){calls++;throw Error('unavailable');}}})});
 assert.equal((await failed(post(BILLING_COMMAND_PATH,raw))).status,503);assert.equal(calls,6);assert.deepEqual(f.calls,[]);
 for(const bad of [{version:BILLING_RATE_VERSION,principalId:id(1),lane:'payment'},{version:BILLING_RATE_VERSION,principalId:id(1),lane:'read',sessionId:id(2)}])assert.throws(()=>parseBillingRateRequest(bad));
});
test('distributed admission is after verified identity and before body and command; cancelled consumption is never refunded or retried',async()=>{
 const {f,config,post}=combinedFixture();let calls=0,finish!:()=>void,started!:()=>void;
 const held=new Promise<void>(r=>{finish=r;}),ready=new Promise<void>(r=>{started=r;});
 const distributed=createBillingDistributedAdmission({reviewed:true,provider:{async consume(request){calls++;started();await held;return {...request,status:'admitted'};}}});
 const bad=createDistributedBillingReviewCandidate({...config,candidateReviewed:true,distributed,verify:async()=>{throw Error('not authenticated');}});
 assert.equal((await bad(post(BILLING_COMMAND_PATH,raw))).status,503);assert.equal(calls,0);
 const run=createDistributedBillingReviewCandidate({...config,candidateReviewed:true,distributed});
 const c=new AbortController(),pending=run(post(BILLING_COMMAND_PATH,raw,c.signal));await ready;
 c.abort();assert.equal((await pending).status,503);finish();await held;assert.equal(calls,1);assert.deepEqual(f.calls,[]);
});
