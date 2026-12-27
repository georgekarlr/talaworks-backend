import {test} from 'node:test';
import assert from 'node:assert/strict';
import {profileRequest} from '../deployment/ceintelly/account-request.mjs';
const origin='https://talaworks.ceintelly.com';
const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://example.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_example',
 TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',
 TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
const request=(body,headers={})=>new Request('https://talaworks-api.ceintelly.com/api/v1/citizen-profile',{method:'POST',body:JSON.stringify(body),
 headers:{origin,'x-talaworks-contract':'2026-11-30.v1','content-type':'application/json','cf-connecting-ip':'192.0.2.1',...headers}});
const auth={authorization:'Bearer '+'a'.repeat(32)};
test('profile requires authentication and cannot call directory actions',async()=>{
 const fail=()=>{throw Error('Unexpected RPC');};
 assert.equal((await profileRequest(request({action:'read'}),env,fail)).status,401);
 assert.equal((await profileRequest(request({action:'manage'},auth),env,fail)).status,400);
 assert.equal((await profileRequest(request({action:'save',x:'A'.repeat(49153)},auth),env,fail)).status,400);
});
test('profile responses are never cached or redirected and conflicts stay visible',async()=>{
 const calls=[];
 const race=await profileRequest(request({action:'save'},auth),env,async(url,opts)=>{
  calls.push([url,opts]);return Response.json({code:'40001',message:'private'},{status:400});
 });
 assert.ok(calls[0][0].endsWith('/tw_citizen_profile_v1'));
 assert.equal(calls[0][1].redirect,'manual');
 assert.equal(calls[0][1].headers.authorization,auth.authorization);
 assert.equal(race.status,409);assert.equal(race.headers.get('cache-control'),'no-store');
 assert.deepEqual(await race.json(),{error:'CONFLICT_REFRESH_AND_RETRY'});
});
