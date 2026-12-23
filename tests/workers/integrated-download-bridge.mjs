import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const runtime=new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'download-bridge-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1'});
try{
 const reports=[];
 for(const mode of ['baseline','prior','corrected','cancel']){
  const r=await runtime.dispatchFetch('https://ci.invalid/'+mode);assert.equal(r.status,200);const report=await r.json();assert.equal(report.mode,mode);
  assert.ok(Array.isArray(report.states));assert.ok(Array.isArray(report.events));
  reports.push(report);
  console.log('DOWNLOAD BRIDGE DIAGNOSTIC: '+JSON.stringify(report));
 }
 // Baseline and prior are historical diagnostics, not acceptance paths:
 // observed reentrant close made the earlier baseline reject.
 const corrected=reports[2];
 assert.equal(corrected.status,200);assert.equal(corrected.length,41);assert.equal(corrected.exact,true);
 assert.equal(corrected.outcome,'finish-acknowledged');
 for(const report of reports)assert.ok(report.states.some(s=>s.at==='before-head'));
 console.log('DOWNLOAD BRIDGE CORRECTION: exact bytes and handoff acknowledged; historical and partial cancel traces captured');
}finally{await runtime.dispose();}
