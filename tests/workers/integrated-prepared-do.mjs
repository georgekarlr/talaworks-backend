import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const dir=mkdtempSync(resolve(tmpdir(),'tw-prepared-do-'));
const make=()=>new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'prepared-do-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat'],cf:false,host:'127.0.0.1',durableObjects:{ADMISSION:{className:'PreparedAdmissionFixture',useSQLite:true},JOURNAL:{className:'PreparedJournalFixture',useSQLite:true}},durableObjectsPersist:dir});
let runtime=make();
async function request(group,action,extra={}){
 const response=await runtime.dispatchFetch('https://ci.invalid/fixture',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({group,action,...extra})});
 return {status:response.status,body:await response.json()};
}
async function run(group,action,extra={},status=200){
 const result=await request(group,action,extra);assert.equal(result.status,status,JSON.stringify(result.body));return result.body;
}
async function restart(){await runtime.dispose();runtime=make();}
try{
 await run('missing','inspect',{},503);
 for(const g of ['normal','rollback','committed','claim','prepare','advance','restored','tampered'])assert.deepEqual(await run(g,'provision'),{code:'provisioned'});
 await run('normal','provision',{},503);
 assert.deepEqual(await run('normal','run',{n:1,proof:true}),{code:'synthetic-work-completed'});
 assert.deepEqual(await run('normal','status'),{revision:4,pending:false,prepared:false,sequence:4});
 const results=await Promise.all([2,3,4].map(n=>request('normal','acquire',{n})));
 assert.ok(results.some(r=>r.status===200&&r.body.code==='granted'));
 assert.ok(results.every(r=>r.status===503||r.status===200&&['granted','denied'].includes(r.body.code)));
 for(const n of [5,6,7])await run('normal','acquire',{n});
 assert.deepEqual(await run('normal','inspect'),{storage:2,cleanup:0,quarantined:0});
 assert.equal((await run('normal','status')).pending,false);
 await run('rollback','acquire',{n:1,fault:'admission-before'},503);
 await run('committed','acquire',{n:1,fault:'admission-after'},503);
 await run('claim','acquire',{n:1,fault:'claim-after'},503);
 await run('prepare','acquire',{n:1,fault:'prepare-after'},503);
 await run('advance','acquire',{n:1,fault:'advance-after'},503);
 await run('tampered','acquire',{n:1,fault:'admission-after'},503);
 await run('tampered','tamper');
 assert.equal((await run('restored','acquire',{n:1})).code,'granted');
 await run('restored','restore');
 await restart();
 for(const g of ['rollback','committed','claim','prepare','tampered']){
  assert.deepEqual(await run(g,'status'),{revision:0,pending:true,prepared:g!=='claim',sequence:1});
  await run(g,'acquire',{n:2},503);
 }
 assert.equal((await run('committed','observe')).revision,1);
 for(const g of ['rollback','claim','prepare'])assert.equal((await run(g,'observe')).revision,0);
 for(const g of ['rollback','committed','claim','prepare'])await run(g,'recover',{},503);
 for(const g of ['rollback','claim','prepare']){
  assert.deepEqual(await run(g,'recover',{proof:true}),{recovered:'unchanged'});
  assert.equal((await run(g,'acquire',{n:2})).code,'granted');
 }
 assert.deepEqual(await run('committed','recover',{proof:true}),{recovered:'committed'});
 assert.deepEqual(await run('committed','status'),{revision:1,pending:false,prepared:false,sequence:1});
 assert.equal((await run('committed','acquire',{n:1})).code,'conflict');
 const next=await run('committed','acquire',{n:2});assert.equal(next.code,'granted');assert.equal(next.lease.fence,2);
 assert.equal((await run('committed','acquire',{n:3})).code,'denied');
 assert.deepEqual(await run('advance','status'),{revision:1,pending:false,prepared:false,sequence:1});
 assert.equal((await run('advance','acquire',{n:1})).code,'conflict');
 assert.equal((await run('tampered','observe')).revision,1);
 await run('tampered','recover',{proof:true},503);
 await run('tampered','acquire',{n:2},503);
 await run('restored','acquire',{n:2},503);
 await run('restored','recover',{proof:true},503);
 assert.equal((await run('restored','status')).pending,true);
 await restart();
 assert.deepEqual(await run('committed','inspect'),{storage:2,cleanup:0,quarantined:0});
 assert.equal((await run('tampered','status')).pending,true);
 assert.deepEqual(await run('normal','inspect'),{storage:2,cleanup:0,quarantined:0});
 await run('missing','inspect',{},503);
 console.log('PREPARED CHECKPOINT DURABLE OBJECTS: exact successor, rollback, lost prepare/commit/advance, recovery, stale/tampered state and restart passed');
}finally{await runtime.dispose();rmSync(dir,{recursive:true,force:true});}
