import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json');
const {Miniflare}=require('miniflare');
const mf=new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1'});
try{
 for(const [path,method,status,body] of [
  ['/health','GET',200,{status:'ok',service:'talaworks-backend',phase:'c2-identity'}],
  ['/ready','GET',503,{status:'not_ready'}],
  ['/api/v1/auth/options','GET',503,{error:'SERVICE_UNAVAILABLE'}],
  ['/api/v1/capabilities','GET',503,{error:'SERVICE_UNAVAILABLE'}],
  ['/api/v1/data-submissions/10000000-0000-4000-8000-000000000001/attachment-reservations/10000000-0000-4000-8000-000000000002/multipart','POST',503,{error:'SERVICE_UNAVAILABLE'}],
  ['/unknown','GET',404,{error:'NOT_FOUND'}],
 ]){
  const r=await mf.dispatchFetch('https://worker.invalid'+path,{method});
  assert.equal(r.status,status,path);assert.deepEqual(await r.json(),body);assert.equal(r.headers.get('cache-control'),'no-store');
 }
 const bad=await mf.dispatchFetch('https://worker.invalid/api/v1/capabilities',{headers:{'content-encoding':'gzip'}});
 assert.equal(bad.status,400);
 console.log('WORKER BRIDGE: 7 checks passed');
}finally{await mf.dispose();}
