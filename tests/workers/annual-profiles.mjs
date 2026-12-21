import assert from 'node:assert/strict';
import {resolve} from 'node:path';

export async function checkAnnualProfiles(Miniflare,bindings){
 const root=process.env.WORKERS_TEST_DIR;
 const base='https://talaworks-api.ceintelly.com/api/v1';
 const org='30000000-0000-4000-8000-000000000001';
 const headers={origin:bindings.FRONTEND_ORIGIN,authorization:'Bearer synthetic.fixture.access-token',
  'cf-connecting-ip':'192.0.2.2','x-talaworks-contract':'2026-11-30.v1'};
 for(const [file,annual] of [['worker.mjs',false],['annual-review.mjs',true]]){
  const calls=[];
  const mf=new Miniflare({
   modules:true,modulesRoot:root,scriptPath:resolve(root,file),compatibilityDate:'2026-07-30',
   compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
   bindings:{...bindings,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',
    TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'true'},
   ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12373',simple:{limit:20,period:60}}},
   outboundService:async req=>{
    const url=new URL(req.url);
    calls.push(url.pathname);
    assert.equal(url.origin,bindings.SUPABASE_URL);
    if(url.pathname==='/auth/v1/user')return Response.json({id:org,email:'owner@fixture.invalid',email_confirmed_at:'2026-01-01'});
    assert.equal(url.pathname,'/rest/v1/rpc/tw_c2_annual_payment_status');
    return Response.json({organizationId:org,currency:'PHP',checkoutAvailable:true});
   }
  });
  try{
   const webhook=base+'/webhooks/paymongo';
   assert.equal((await mf.dispatchFetch(webhook)).status,annual?405:503);
   assert.equal((await mf.dispatchFetch(webhook,{method:'POST'})).status,503);
   assert.deepEqual(calls,[]);
   const path=base+'/organizations/'+org;
   const status=await mf.dispatchFetch(path+'/annual-payment',{headers});
   assert.equal(status.status,200);
   assert.deepEqual(await status.json(),{organizationId:org,currency:'PHP'});
   const checkout=await mf.dispatchFetch(path+'/annual-checkout',{method:'POST',headers:{...headers,'content-type':'application/json'},body:'{}'});
   assert.equal(checkout.status,503);
   assert.deepEqual(calls,['/auth/v1/user','/rest/v1/rpc/tw_c2_annual_payment_status','/auth/v1/user']);
  }finally{await mf.dispose();}
 }
 console.log('PASS inactive webhook isolation and read-only annual status without payment authority');
}
