import {test} from 'node:test';
import assert from 'node:assert/strict';
import {intakePolicy} from '../src/workers/intake-policy.ts';
import {randomUUID} from 'node:crypto';

test('policy API binds the caller and group and rejects other origins and stale writes',async()=>{
 const origin='https://app.example.test',token='Bearer '+randomUUID();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://test.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_example',
  TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
  TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',
  TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 const input={organizationId:randomUUID(),groupId:randomUUID(),action:'read'};
 const req=(patch={})=>new Request('https://talaworks-api.ceintelly.com/api/v1/intake-policy',{method:'POST',
  headers:{origin,'content-type':'application/json','cf-connecting-ip':'192.0.2.1','x-talaworks-contract':'2026-11-30.v1',authorization:token,...patch},
  body:JSON.stringify(input)});
 let calls=0;
 const mock:typeof fetch=async(url,opts)=>{
  calls++;
  assert.equal(url,env.SUPABASE_URL+'/rest/v1/rpc/tw_intake_policy_v1');
  assert.equal(new Headers(opts?.headers).get('authorization'),token);
  assert.equal(opts?.redirect,'manual');
  assert.deepEqual(JSON.parse(String(opts?.body)),{p_input:input});
  return Response.json({...input,revision:2,policy:{mode:'always'},received:0,serverTime:Date.now()});
 };
 assert.equal((await intakePolicy(req({origin:'https://other.example.test'}),env,mock)).status,403);
 assert.equal((await intakePolicy(req({authorization:''}),env,mock)).status,401);
 assert.equal((await intakePolicy(req(),{...env,TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'false'},mock)).status,503);
 assert.equal(calls,0);
 assert.equal((await intakePolicy(req(),env,mock)).status,200);
 assert.equal(calls,1);
 for(const status of [301,302,307,308]){
  let hops=0;
  const redirected=await intakePolicy(req(),env,async(_url,opts)=>{
   hops++;assert.equal(opts?.redirect,'manual');
   return Response.redirect('https://other.example.test/',status);
  });
  assert.equal(redirected.status,503);assert.equal(hops,1);
  assert.equal(redirected.headers.get('location'),null);
 }
 assert.equal((await intakePolicy(req(),env,async()=>Response.json({code:'40001'},{status:400}))).status,409);
 assert.equal((await intakePolicy(req(),env,async()=>Response.json({...input,groupId:randomUUID()}))).status,503);
});
