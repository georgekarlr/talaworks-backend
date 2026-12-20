import {test} from 'node:test';
import assert from 'node:assert/strict';
import {annualWebhookHealth} from '../src/billing/webhook-readiness.ts';
const env={TALAWORKS_ANNUAL_WEBHOOK_ID:'hook_offline',PAYMONGO_SECRET_KEY:'sk_live_'+'offline_fixture',PAYMONGO_WEBHOOK_SECRET:'local-signing-fixture'};
const attrs={events:['payment.paid','payment.failed','checkout_session.payment.paid'],status:'enabled',livemode:true,
  url:'https://talaworks-api.ceintelly.com/api/v1/webhooks/paymongo',secret_key:env.PAYMONGO_WEBHOOK_SECRET};
const health=(changes:Record<string,unknown>={})=>annualWebhookHealth(env,async(url,init)=>{
  assert.equal(url,'https://api.paymongo.com/v1/webhooks/hook_offline');
  assert.equal(init?.redirect,'manual');
  assert.equal(init?.method,'GET');
  return Response.json({data:{id:'hook_offline',type:'webhook',attributes:{...attrs,...changes}}});
});
test('health checks the specific live webhook and all three event names without returning secret values',async()=>{
  assert.equal(await health(),'verified');
  assert.equal(await health({url:'https://other.example'}),'endpoint_mismatch');
  assert.equal(await health({livemode:false}),'endpoint_mismatch');
  assert.equal(await health({events:attrs.events.slice(0,2)}),'events_mismatch');
  assert.equal(await health({secret_key:'wrong'}),'secret_mismatch');
  assert.equal(await health({secret_key:'***'}),'secret_unavailable');
});
test('test keys and arbitrary paths never initiate a request',async()=>{
  for(const changes of [{PAYMONGO_SECRET_KEY:'sk_test_offline'},{TALAWORKS_ANNUAL_WEBHOOK_ID:'hook_../../other'}]){
    assert.equal(await annualWebhookHealth({...env,...changes},async()=>assert.fail()),'configuration_missing');
  }
  assert.equal(await annualWebhookHealth(env,async()=>{throw Error('sensitive');}),'read_failed');
});
