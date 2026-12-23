import assert from 'node:assert/strict';
import test from 'node:test';
import {subscriptionHandler} from '../deployment/subscriptions/subscription-handler.mjs';

test('only a scoped session can reach the subscription command and no provider secret is sent',async()=>{
 const url='https://talaworks-api.ceintelly.com/api/v1/subscription-admin';
 const origin='https://example.test';
 const headers={origin,'content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',
  authorization:'Bearer fixture-synthetic-user-token','cf-connecting-ip':'192.0.2.1'};
 const env={FRONTEND_ORIGIN:origin,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
  TALAWORKS_SUBSCRIPTION_ADMIN_REVIEWED:'true',SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 let calls=0;
 const handler=subscriptionHandler({fetch:()=>new Response('unchanged')},async(input,init={})=>{
  calls++;
  assert.equal(init.redirect,'manual');
  if(calls===3)return Response.json({superadmin:true},{status:307,headers:{location:'https://example.test/'}});
  assert.equal(input,env.SUPABASE_URL+'/rest/v1/rpc/tw_c2_subscription_admin');
  assert.equal(new Headers(init.headers).get('authorization'),headers.authorization);
  assert.deepEqual(JSON.parse(String(init.body)),{p_input:{action:'access'}});
  return calls===1?Response.json({superadmin:true}):Response.json({code:'42501',message:'private-details'},{status:403});
 });
 const command=(h={},body={action:'access'})=>new Request(url,{method:'POST',headers:{...headers,...h},body:JSON.stringify(body)});
 assert.equal(await (await handler(new Request(url+'/other'),env,{})).text(),'unchanged');
 assert.equal((await handler(command(),{...env,TALAWORKS_SUBSCRIPTION_ADMIN_REVIEWED:'false'},{})).status,503);
 assert.equal((await handler(command({origin:'https://other.test'}),env,{})).status,403);
 assert.equal((await handler(command({authorization:''}),env,{})).status,401);
 assert.equal((await handler(command({},{action:'assign-role'}),env,{})).status,400);
 assert.equal(calls,0);
 const ok=await handler(command(),env,{});
 assert.equal(ok.headers.get('cache-control'),'no-store');
 assert.equal(ok.headers.get('access-control-allow-origin'),origin);
 assert.deepEqual(await ok.json(),{superadmin:true});
 const denied=await handler(command(),env,{});
 assert.deepEqual(await denied.json(),{error:'ACCESS_DENIED'});
 const redirect=await handler(command(),env,{});
 assert.equal(redirect.status,503);
 assert.deepEqual(await redirect.json(),{error:'SERVICE_UNAVAILABLE'});
 assert.equal(calls,3);
});
