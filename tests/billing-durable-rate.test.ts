import test from 'node:test';
import assert from 'node:assert/strict';
import {BILLING_RATE_VERSION,createBillingDistributedAdmission} from '../src/workers/billing-distributed-admission.ts';
import {BILLING_DO_POLICY,consumeBillingDurableRate,createBillingDurableObjectProvider} from '../src/workers/billing-durable-rate.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const request=(n=1,lane:'read'|'command'='read')=>({version:BILLING_RATE_VERSION,principalId:id(n),lane});
function storage(){
 const values=new Map<string,unknown>();
 return {values,transactionSync<T>(work:()=>T):T{
  const old=new Map(values);try{return work();}catch(e){values.clear();for(const [k,v] of old)values.set(k,v);throw e;}
 },kv:{get(key:string){return values.get(key);},put(key:string,value:unknown){values.set(key,structuredClone(value));}}};
}
test('durable rate core enforces shared total and command limits and bounded window reset',()=>{
 const store=storage();let now=1000;const run=(lane:'read'|'command')=>consumeBillingDurableRate(store,id(1),request(1,lane),()=>now);
 for(let i=0;i<BILLING_DO_POLICY.commands;i++)assert.equal(run('command').status,'admitted');
 assert.equal(run('command').status,'limited');
 for(let i=BILLING_DO_POLICY.commands;i<BILLING_DO_POLICY.total;i++)assert.equal(run('read').status,'admitted');
 assert.equal(run('read').status,'limited');assert.equal(store.values.size,1);
 now+=BILLING_DO_POLICY.windowMs-1;assert.equal(run('read').status,'limited');
 now++;assert.equal(run('command').status,'admitted');
 assert.equal((store.values.values().next().value as {total:number}).total,1);
});
test('durable rate core rejects wrong object, extra fields, malformed state and backward clock without resetting allowance',()=>{
 const store=storage();const run=(now:number)=>consumeBillingDurableRate(store,id(1),request(),()=>now);
 assert.equal(run(1000).status,'admitted');
 assert.throws(()=>consumeBillingDurableRate(store,id(2),request(),()=>1000));
 assert.throws(()=>consumeBillingDurableRate(store,id(1),{...request(),limit:1000},()=>1000));
 assert.throws(()=>run(999));assert.equal(run(1000).status,'admitted');
 const k=store.values.keys().next().value!;store.values.set(k,{version:99});
 assert.throws(()=>run(1001));assert.deepEqual(store.values.get(k),{version:99});
});
test('optional provider shares principal across reconstructed clients and isolates other principal',async()=>{
 const stores=new Map<string,ReturnType<typeof storage>>();let calls=0;
 const namespace={getByName(name:string){
  if(!stores.has(name))stores.set(name,storage());
  return {async consume(raw:unknown){calls++;return consumeBillingDurableRate(stores.get(name)!,name,raw,()=>1000);}};
 }};
 const signal=new AbortController().signal;
 const disabled=createBillingDurableObjectProvider({namespace});
 await assert.rejects(disabled.consume(request(),signal));assert.equal(calls,0);
 const make=()=>createBillingDistributedAdmission({reviewed:true,provider:createBillingDurableObjectProvider({namespace,reviewed:true})});
 const a=make(),b=make();
 const outcomes=await Promise.all(Array.from({length:BILLING_DO_POLICY.commands+4},(_,i)=>(i%2?a:b).admit({principalId:id(1),sessionId:id(10+i)},'command',signal)));
 assert.equal(outcomes.filter(Boolean).length,BILLING_DO_POLICY.commands);
 assert.equal(await make().admit({principalId:id(1),sessionId:id(99)},'command',signal),false);
 assert.equal(await b.admit({principalId:id(2),sessionId:id(99)},'command',signal),true);assert.equal(stores.size,2);
});
test('durable provider does not retry or refund late cancellation or failed RPC',async()=>{
 let calls=0;const c=new AbortController();
 const provider=createBillingDurableObjectProvider({reviewed:true,namespace:{getByName(){return {async consume(){calls++;c.abort();return {...request(),status:'admitted'};}};}}});
 await assert.rejects(provider.consume(request(),c.signal));assert.equal(calls,1);
 await assert.rejects(provider.consume(request(),c.signal));assert.equal(calls,1);
 const failed=createBillingDurableObjectProvider({reviewed:true,namespace:{getByName(){return {async consume(){calls++;throw Error('unknown acknowledgment');}};}}});
 await assert.rejects(failed.consume(request(),new AbortController().signal));assert.equal(calls,2);
});
