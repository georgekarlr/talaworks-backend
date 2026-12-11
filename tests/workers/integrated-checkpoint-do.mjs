import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const dir=mkdtempSync(resolve(tmpdir(),'tw-checkpoint-do-'));
const make=()=>new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'checkpoint-do-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat'],cf:false,host:'127.0.0.1',durableObjects:{ADMISSION:{className:'CheckpointAdmissionFixture',useSQLite:true},JOURNAL:{className:'CheckpointJournalFixture',useSQLite:true}},durableObjectsPersist:dir});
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
 for(const g of ['normal','rollback','committed','claim','advance','restored'])assert.deepEqual(await run(g,'provision'),{code:'provisioned'});
 await run('normal','provision',{},503);
 assert.deepEqual(await run('normal','run',{n:1,proof:true}),{code:'synthetic-work-completed'});
 assert.deepEqual(await run('normal','status'),{revision:4,pending:false,sequence:4});
 // Shared checkpoint has one pending transaction. Racing requests may fail
 // closed rather than queue; sequential requests prove the capacity bound.
 const results=await Promise.all([2,3,4].map(n=>request('normal','acquire',{n})));
 assert.ok(results.some(r=>r.status===200&&r.body.code==='granted'));
 assert.ok(results.every(r=>r.status===503||r.status===200&&['granted','denied'].includes(r.body.code)));
 for(const n of [5,6,7])await run('normal','acquire',{n});
 assert.deepEqual(await run('normal','inspect'),{storage:2,cleanup:0,quarantined:0});
 assert.equal((await run('normal','status')).pending,false);
 await run('rollback','acquire',{n:1,fault:'admission-before'},503);
 await run('committed','acquire',{n:1,fault:'admission-after'},503);
 await run('claim','acquire',{n:1,fault:'claim-after'},503);
 await run('advance','acquire',{n:1,fault:'advance-after'},503);
 assert.equal((await run('restored','acquire',{n:1})).code,'granted');
 await run('restored','restore');
 await restart();
 for(const g of ['rollback','committed','claim']){
  assert.deepEqual(await run(g,'status'),{revision:0,pending:true,sequence:1});
  await run(g,'acquire',{n:2},503);
 }
 assert.equal((await run('committed','observe')).revision,1);
 assert.equal((await run('rollback','observe')).revision,0);
 assert.equal((await run('claim','observe')).revision,0);
 await run('rollback','recover',{},503);
 assert.deepEqual(await run('rollback','recover',{proof:true}),{recovered:true});
 assert.deepEqual(await run('claim','recover',{proof:true}),{recovered:true});
 assert.equal((await run('rollback','acquire',{n:2})).code,'granted');
 assert.equal((await run('claim','acquire',{n:2})).code,'granted');
 // Never adopt a changed head from revision alone.
 await run('committed','recover',{proof:true},503);
 await run('committed','acquire',{n:2},503);
 assert.deepEqual(await run('committed','status'),{revision:0,pending:true,sequence:1});
 assert.deepEqual(await run('advance','status'),{revision:1,pending:false,sequence:1});
 assert.equal((await run('advance','acquire',{n:1})).code,'conflict');
 await run('restored','acquire',{n:2},503);
 await run('restored','recover',{proof:true},503);
 assert.equal((await run('restored','status')).pending,true);
 assert.deepEqual(await run('normal','inspect'),{storage:2,cleanup:0,quarantined:0});
 await run('missing','inspect',{},503);
 console.log('CHECKPOINT DURABLE OBJECTS: separate persisted stores, lifecycle, contention, restart, lost acknowledgments and restricted recovery passed');
}finally{await runtime.dispose();rmSync(dir,{recursive:true,force:true});}
