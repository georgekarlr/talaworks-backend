import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const runtime=new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'download-bridge-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1'});
try{
 const reports=[];
 for(const mode of ['baseline','prior','cancel']){
  const r=await runtime.dispatchFetch('https://ci.invalid/'+mode);assert.equal(r.status,200);const report=await r.json();assert.equal(report.mode,mode);
  assert.ok(Array.isArray(report.states));assert.ok(Array.isArray(report.events));
  reports.push(report);
  console.log('DOWNLOAD BRIDGE DIAGNOSTIC: '+JSON.stringify(report));
 }
 const baseline=reports[0];
 assert.equal(baseline.status,200);assert.equal(baseline.exact,true);
 assert.equal(baseline.outcome,'finish-acknowledged');
 // Prior and partial-cancel paths are observational: the goal is to
 // characterize bridge behavior, not claim a fix or assume Node parity.
 assert.ok(reports[1].states.some(s=>s.at==='before-head'));
 assert.ok(reports[2].states.some(s=>s.at==='before-head'));
 console.log('DOWNLOAD BRIDGE BASELINE: exact bytes and finish acknowledgment verified; prior and cancel traces captured');
}finally{await runtime.dispose();}
