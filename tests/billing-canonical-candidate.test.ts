import test from 'node:test';
import assert from 'node:assert/strict';
import {createBillingCanonicalCandidate} from '../src/workers/billing-canonical-candidate.ts';
import {billingCanonicalFixture} from './fixtures/billing-canonical-env.ts';

const host='https://talaworks-api.ceintelly.com',front='https://talaworks.ceintelly.com';
const userPath='/api/v1/billing/invoices/01234567-89ab-cdef-0123-456789abcdef/status';
const providerPath='/api/v1/webhooks/paymongo';
function fixture(){
 const {env,calls}=billingCanonicalFixture();
 let network=0,base=0;
 const noNetwork:typeof fetch=async()=>{network++;throw Error('Unexpected outbound call');};
 const existing=async()=>{base++;return Response.json({base:true});};
 const app=createBillingCanonicalCandidate(env,{identityHttp:noNetwork,userRpcHttp:noNetwork,providerRpcHttp:noNetwork,providerHttp:noNetwork},existing);
 return {app,env,calls,stats:()=>({network,base})};
}
test('actual factory composition retains preflight and rejects unauthenticated user/provider traffic without RPC',async()=>{
 const f=fixture();
 const preflight=await f.app.fetch(new Request(host+userPath,{method:'OPTIONS',headers:{origin:front,'access-control-request-method':'GET','access-control-request-headers':'authorization,x-talaworks-contract'}}),{},{});
 assert.equal(preflight.status,204);
 assert.equal(preflight.headers.get('access-control-allow-origin'),front);
 const user=await f.app.fetch(new Request(host+userPath,{headers:{origin:front}}),{},{});
 assert.equal(user.status,401);
 const provider=await f.app.fetch(new Request(host+providerPath,{method:'POST',headers:{origin:front,'content-type':'application/json'},body:'{}'}),{},{});
 assert.equal(provider.status,403);
 assert.equal(provider.headers.get('access-control-allow-origin'),null);
 assert.deepEqual(f.calls,[]);
 assert.deepEqual(f.stats(),{network:0,base:0});
});
test('actual composed provider edge rejects invalid raw signature without invoking either RPC transport',async()=>{
 const f=fixture();
 const response=await f.app.fetch(new Request(host+providerPath,{method:'POST',headers:{'content-type':'application/json','cf-connecting-ip':'192.0.2.10','paymongo-signature':'invalid-fixture'},body:'{}'}),{},{});
 assert.equal(response.status,400);
 assert.deepEqual(await response.json(),{accepted:false});
 assert.equal(response.headers.get('access-control-allow-origin'),null);
 assert.deepEqual(f.calls,['provider:billing-provider:192.0.2.10']);
 assert.deepEqual(f.stats(),{network:0,base:0});
 assert.deepEqual(await (await f.app.fetch(new Request(host+'/api/v1/capabilities'),{},{})).json(),{base:true});
 assert.deepEqual(f.stats(),{network:0,base:1});
});
