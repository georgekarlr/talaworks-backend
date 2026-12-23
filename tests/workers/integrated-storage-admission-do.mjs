// Local workerd only. Named Workers have distinct dispatcher instances and
// share the same SQLite authority/journal/evidence objects via private RPC.
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const dir=mkdtempSync(resolve(tmpdir(),'tw-edge-admission-'));
const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
const classes={ADMISSION:{className:'EdgeAdmissionFixture',useSQLite:true},JOURNAL:{className:'EdgeJournalFixture',useSQLite:true},EVIDENCE:{className:'EdgeEvidenceFixture',useSQLite:true}};
const remote=Object.fromEntries(Object.entries(classes).map(([key,value])=>[key,{...value,scriptName:'authority'}]));
const common={modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'storage-admission-do-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat']};
const make=()=>new Miniflare({host:'127.0.0.1',cf:false,durableObjectsPersist:dir,workers:[
 {...common,name:'authority',bindings:{FIXTURE_ROLE:'authority',FIXTURE_RECOVERY:'true'},durableObjects:classes,serviceBindings:{EDGE_A:'edge-a',EDGE_B:'edge-b'}},
 ...['edge-a','edge-b'].map((name,i)=>({...common,name,bindings:{...flags,FIXTURE_ROLE:'edge'},durableObjects:remote,ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:String(12370+i),simple:{limit:50,period:60}}}}))
]});
const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const base='https://talaworks-api.ceintelly.com/api/v1/data-submissions/'+uid(50);
const transfer=base+'/attachment-reservations/'+uid(51)+'/transfer';
const download=base+'/submitted-attachments/'+uid(52)+'/download';
const status=base+'/attachment-reservations/'+uid(51)+'/multipart/'+uid(53)+'/status';
let runtime=make();
const a='a',b='b';
async function control(action,extra={},expected=200){
 const r=await runtime.dispatchFetch('https://ci.invalid/fixture',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({action,...extra})});
 const body=await r.json();assert.equal(r.status,expected,JSON.stringify(body));return body;
}
function run(edge,n,path=download){
 const upload=path===transfer,post=upload||path===status;
 return runtime.dispatchFetch(path,{method:post?'POST':'GET',headers:{'x-fixture-edge':edge,authorization:'Bearer fixture-edge-actor-'+n+'-000000000000',origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1',...(upload?{'content-type':'application/octet-stream','content-length':'1','x-talaworks-draft-revision':'1'}:path===status?{'x-talaworks-draft-revision':'1','x-talaworks-case-revision':'1'}:{})},...(upload?{body:Uint8Array.of(42)}:{})});
}
async function json(r,expected,body){assert.equal(r.status,expected,await r.clone().text());assert.deepEqual(await r.json(),body);}
async function binary(r){
 assert.equal(r.status,200,await r.clone().text());assert.equal(r.headers.get('cache-control'),'private, no-store');
 assert.equal(r.headers.get('content-disposition'),'attachment');assert.equal(r.headers.get('x-talaworks-verified-length'),null);
 assert.deepEqual(new Uint8Array(await r.arrayBuffer()),Uint8Array.of(42));
}
let held;
try{
 await control('inspect',{},503);
 await control('provision');
 for(const edge of [a,b])await json(await run(edge,1,base+'/attachments'),200,{items:[]});
 await control('configure',{mode:'hold'});
 let early;
 held=run(a,1).then(r=>{early={status:r.status};return r;},e=>{early={transportFailure:true};throw e;});
 // Attach rejection observation immediately; the original promise remains
 // mandatory below, and an early response fails the contention assertion.
 void held.catch(()=>{});
 const until=Date.now()+10000;
 let observed=await control('stats');
 while(!observed.active&&!early&&Date.now()<until){await new Promise(r=>setTimeout(r,20));observed=await control('stats');}
 if(!observed.active)assert.fail('held execution never entered: '+JSON.stringify({early:early??null,observed,journal:await control('journal')}));
 assert.deepEqual(observed,{calls:1,checks:0,active:true,complete:false});
 assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:0});
 await json(await run(b,1,transfer),429,{error:'TRY_AGAIN_LATER'});
 await json(await run(b,2,transfer),429,{error:'TRY_AGAIN_LATER'});
 await json(await run(b,2,base+'/attachments'),200,{items:[]});
 assert.deepEqual(await control('stats'),observed);
 await control('release');
 await binary(await held);held=undefined;
 assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
 await control('configure',{mode:'normal'});
 await json(await run(b,2,transfer),200,{ok:true});
 await json(await run(a,3,status),200,{ok:true});
 assert.deepEqual(await control('stats'),{calls:3,checks:3,active:false,complete:true});
 assert.equal((await control('journal')).pending,false);
 // Synthetic provider completed, but its separate verifier refuses evidence.
 await control('configure',{mode:'deny'});
 await json(await run(a,1),503,{error:'SERVICE_UNAVAILABLE'});
 assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
 assert.deepEqual(await control('stats'),{calls:4,checks:4,active:false,complete:true});
 const checkpoint=await control('journal');assert.equal(checkpoint.pending,false);
 await runtime.dispose();runtime=make();
 assert.deepEqual(await control('journal'),checkpoint);
 assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
 await json(await run(b,2,transfer),429,{error:'TRY_AGAIN_LATER'});
 assert.deepEqual(await control('stats'),{calls:4,checks:4,active:false,complete:true});
 console.log('PREPARED STORAGE EDGE ADMISSION: named Worker contention, read/write/local routing, synthetic evidence, exact response, quarantine and restart passed');
 // A completed execution is not sufficient until the explicit independent
 // fixture recovery marker has been durably established.
 await control('reconcile',{},503);
 assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
 assert.deepEqual(await control('stats'),{calls:4,checks:5,active:false,complete:true});
 await control('stageRecovery');
 await control('stageRecovery',{},503);
 await control('replayExecution',{},503);
 const prepared=await control('journal');assert.equal(prepared.pending,false);
 await runtime.dispose();runtime=make();
 assert.deepEqual(await control('journal'),prepared);
 for(const variant of ['fence','actor','session','kind'])assert.deepEqual(await control('reconcile',{variant}),{code:'conflict'});
 assert.deepEqual(await control('reconcile',{variant:'id'}),{code:'absent'});
 assert.deepEqual(await control('reconcile',{variant:'settled'}),{code:'invalid_phase'});
 assert.deepEqual(await control('stats'),{calls:4,checks:5,active:false,complete:true});
 assert.deepEqual(await control('inspect'),{storage:1,cleanup:0,quarantined:1});
 await json(await run(b,2,transfer),429,{error:'TRY_AGAIN_LATER'});
 assert.deepEqual(await control('reconcile'),{code:'released'});
 assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
 assert.deepEqual(await control('stats'),{calls:4,checks:6,active:false,complete:true});
 assert.deepEqual(await control('reconcile'),{code:'absent'});
 await control('replayExecution',{},503);
 const recovered=await control('journal');assert.equal(recovered.pending,false);
 await runtime.dispose();runtime=make();
 assert.deepEqual(await control('journal'),recovered);
 assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
 await control('configure',{mode:'normal'});
 await json(await run(b,2,transfer),200,{ok:true});
 // An old recovery marker can neither release a new fence nor execute again.
 assert.deepEqual(await control('reconcile'),{code:'absent'});
 await control('replayExecution',{},503);
 assert.deepEqual(await control('stats'),{calls:5,checks:7,active:false,complete:true});
 assert.deepEqual(await control('inspect'),{storage:0,cleanup:0,quarantined:0});
 assert.equal((await control('journal')).pending,false);
 console.log('PREPARED STORAGE EDGE RECONCILIATION: proof denial, persisted explicit marker, exact fence/scope, stale replay rejection, restart and capacity reuse passed');
}finally{
 if(held){try{await control('release');}catch{}await held.catch(()=>{});}
 await runtime.dispose();rmSync(dir,{recursive:true,force:true});
}
