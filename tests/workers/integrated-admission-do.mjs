import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const dir=mkdtempSync(resolve(tmpdir(),'tw-do-admission-'));
const make=()=>new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'admission-do-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat'],cf:false,host:'127.0.0.1',durableObjects:{ADMISSION_FIXTURE:{className:'AdmissionFixture',useSQLite:true}},durableObjectsPersist:dir});
let runtime=make();
async function run(input,status=200,path='/primary'){
 const r=await runtime.dispatchFetch('https://ci.invalid'+path,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(input)});
 const body=await r.json();assert.equal(r.status,status,JSON.stringify(body));return body;
}
const inspect=(now=100)=>run({action:'inspect',now});
try{
 assert.deepEqual(await run({action:'inspect'},503,'/unprovisioned'),{error:'ADMISSION_AUTHORITY_UNAVAILABLE'});
 assert.deepEqual(await run({action:'provision'}),{code:'provisioned'});
 await run({action:'provision'},503);
 await run({action:'acquire',n:1,fault:'before'},503);
 assert.deepEqual(await inspect(),{storage:0,cleanup:0,quarantined:0});
 await run({action:'acquire',n:1,fault:'after'},503);
 assert.equal((await run({action:'acquire',n:1})).code,'conflict');
 const results=await Promise.all([2,3,4,5,6].map(n=>run({action:'acquire',n,kind:n>=5?'cleanup':'write'})));
 const storage=results.slice(0,3).filter(x=>x.code==='granted'),cleanup=results.slice(3).filter(x=>x.code==='granted');
 assert.equal(storage.length,1);assert.equal(cleanup.length,1);assert.equal(results.filter(x=>x.code==='denied').length,3);
 assert.deepEqual([storage[0].lease.fence,cleanup[0].lease.fence].sort(),[2,3]);
 const lease=storage[0].lease;
 await run({action:'begin',lease,fault:'after'},503);
 assert.equal((await run({action:'begin',lease})).code,'invalid_phase');
 await run({action:'settled',lease},503);
 assert.deepEqual(await inspect(),{storage:2,cleanup:1,quarantined:0});
 await runtime.dispose();runtime=make();
 assert.deepEqual(await inspect(),{storage:2,cleanup:1,quarantined:0});
 assert.equal((await run({action:'acquire',n:1})).code,'conflict');
 assert.equal((await run({action:'begin',lease})).code,'invalid_phase');
 assert.deepEqual(await inspect(1100),{storage:2,cleanup:1,quarantined:3});
 assert.equal((await run({action:'acquire',n:7,now:1100})).code,'denied');
 await run({action:'reconciled',lease,now:1100},503);
 // A lost inspection acknowledgement must NOT release the lease.
 await run({action:'reconciled',lease,proof:true,now:1100,fault:'after',faultTransaction:1},503);
 assert.deepEqual(await inspect(1100),{storage:2,cleanup:1,quarantined:3});
 // A pre-commit release failure must roll back the release itself.
 await run({action:'reconciled',lease,proof:true,now:1100,fault:'before',faultTransaction:2},503);
 assert.deepEqual(await inspect(1100),{storage:2,cleanup:1,quarantined:3});
 // Only the second transaction commits a verified release.
 await run({action:'reconciled',lease,proof:true,now:1100,fault:'after',faultTransaction:2},503);
 await runtime.dispose();runtime=make();
 assert.deepEqual(await inspect(1100),{storage:1,cleanup:1,quarantined:2});
 const next=await run({action:'acquire',n:7,now:1100});assert.equal(next.code,'granted');assert.equal(next.lease.fence,4);
 assert.equal((await run({action:'reconciled',lease,proof:true,now:1100})).code,'absent');
 assert.deepEqual(await inspect(1100),{storage:2,cleanup:1,quarantined:2});
 await run({action:'inspect'},503); // trusted clock regression fails closed
 await run({action:'inspect',now:1100},503,'/unprovisioned');
 console.log('DURABLE OBJECT ADMISSION: atomic contention, rollback, lost acknowledgments, quarantine, restart and fencing passed');
}finally{await runtime.dispose();rmSync(dir,{recursive:true,force:true});}
