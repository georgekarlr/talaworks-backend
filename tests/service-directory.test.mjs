import {test} from 'node:test';
import assert from 'node:assert/strict';
import {directoryRequest} from '../deployment/ceintelly/service-directory.mjs';
const origin='https://talaworks.ceintelly.com';
const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://example.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_example',
 TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',
 TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
const request=(body,headers={})=>new Request('https://talaworks-api.ceintelly.com/api/v1/service-directory',{method:'POST',body:JSON.stringify(body),
 headers:{origin,'x-talaworks-contract':'2026-11-30.v1','content-type':'application/json','cf-connecting-ip':'192.0.2.1',...headers}});
test('anonymous access is limited to public listings',async()=>{
 const calls=[];
 const rpc=async(url,opts)=>{calls.push([url,opts]);return Response.json({categories:[],items:[]})};
 const run=(body,headers)=>directoryRequest(request(body,headers),env,rpc);
 for(const action of ['manage','service','profile','favorite','brand','appearance'])assert.equal((await run({action})).status,401);
 assert.equal((await run({action:'browse'},{origin:'https://wrong.test'})).status,403);
 assert.equal((await run({action:'browse',query:'x'.repeat(17000)})).status,400);
 const r=await run({action:'browse'});
 assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');
 assert.equal(calls.length,1);assert.ok(calls[0][0].endsWith('/tw_directory_public_v1'));
 assert.equal(calls[0][1].headers.authorization,undefined);
});
test('authenticated changes retain access checks and reject stale writes',async()=>{
 const calls=[];
 const res=await directoryRequest(request({action:'service'},{authorization:'Bearer '+'a'.repeat(32)}),env,async(url,opts)=>{
  calls.push([url,opts]);return Response.json({code:'40001',message:'internal'},{status:400});
 });
 assert.ok(calls[0][0].endsWith('/tw_directory_v1'));assert.equal(calls[0][1].redirect,'manual');
 assert.equal(res.status,409);assert.deepEqual(await res.json(),{error:'CONFLICT_REFRESH_AND_RETRY'});
});
