import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {reviewedAnnualCheckout} from '../src/workers/annual-billing-boundary.ts';
import {checkoutCommand} from '../src/http/annual-checkout.ts';
import type {OnlineGateway} from '../src/http/gateway.ts';

const owner={organizationId:randomUUID(),principalId:randomUUID()};
const enabled={TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
  TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'true'};
const command={action:'check' as const,amount:10000,started:new Date().toISOString()};
const start={action:'start' as const,amount:10000,version:1,revision:1};
const signal=new AbortController().signal;

test('without an approved private service the public API cannot advertise checkout',()=>{
 assert.equal(reviewedAnnualCheckout(enabled),undefined);
 for(const key of Object.keys(enabled)){
  assert.equal(reviewedAnnualCheckout({...enabled,[key]:'false',TALAWORKS_ANNUAL_BILLING:{
    annualCheckout:async()=>{throw Error('unexpected');}}}),undefined);
 }
});
test('the private binding can return only the requested organization and a safe status or hosted handoff',async()=>{
 const checkout={organizationId:owner.organizationId,status:'checkout' as const,checkoutUrl:'https://checkout.paymongo.com/fixture'};
 let result=checkout;
 const client=reviewedAnnualCheckout({...enabled,TALAWORKS_ANNUAL_BILLING:{annualCheckout:async()=>({...result,extra:'sensitive'})}})!;
 await assert.rejects(client.execute(owner,command,signal));
 assert.deepEqual(await client.execute(owner,start,signal),checkout);
 result={...checkout,organizationId:randomUUID()};
 await assert.rejects(client.execute(owner,start,signal));
 result={...checkout,checkoutUrl:'https://checkout.paymongo.com.example.test/session'};
 await assert.rejects(client.execute(owner,start,signal));
});
test('stale receipts and denied owner reads block payment before private dispatch',async()=>{
 const allowed=reviewedAnnualCheckout({...enabled,TALAWORKS_ANNUAL_BILLING:{annualCheckout:async()=>{throw Error('unexpected');}}})!;
 const gateway={verifiedTransferActor:async()=>owner,rpc:async(name:string)=>name==='tw_c2_annual_payment_status'?
   {organizationId:owner.organizationId,currency:'PHP',pending:null,receipts:[{invoiceId:randomUUID()}]}:
   {organizationId:owner.organizationId,currency:'PHP',months:12,savedAt:command.started,version:1,revision:1,savedVersion:1,annualMinor:10000}};
 const invoke=(org:string)=>checkoutCommand(allowed,gateway as unknown as OnlineGateway,'token',org,{...start,lastInvoice:null},signal);
 await assert.rejects(invoke(owner.organizationId),{status:409});
 await assert.rejects(invoke(randomUUID()),{status:403});
});
