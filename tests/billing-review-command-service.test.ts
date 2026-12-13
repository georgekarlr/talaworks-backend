import test from 'node:test';
import assert from 'node:assert/strict';
import {BILLING_COMMAND_PATH,BILLING_COMMAND_VERSION,createBillingQuoteCommandService,parseBillingQuoteOperation} from '../src/http/billing-review-command-service.ts';
import {createBillingQuoteCommandCandidate} from '../src/workers/billing-command-candidate.ts';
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
