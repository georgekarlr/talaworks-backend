import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const dir=mkdtempSync(resolve(tmpdir(),'tw-anchored-checkpoint-'));
const order=['anchor:prepare','witness:prepare','execution','admission','journal','witness:advance','anchor:advance'];
let release,entered=false;
const held=new Promise(r=>{release=r;});
const hold=async req=>{
 assert.equal(new URL(req.url).origin,'https://hold.fixture.invalid');assert.equal(req.method,'POST');
 assert.deepEqual(await req.json(),{group:'race',stage:'anchor:prepare'});entered=true;await held;return new Response('ok');
};
const make=()=>new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'anchored-checkpoint-do-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat'],cf:false,host:'127.0.0.1',durableObjects:{RECORD:{className:'AnchoredRecordFixture',useSQLite:true},COORDINATOR:{className:'AnchoredCoordinatorFixture',useSQLite:true}},serviceBindings:{HOLD:hold},durableObjectsPersist:dir});
let runtime=make(),pending;
async function request(group,action){
 const r=await runtime.dispatchFetch('https://ci.invalid/fixture',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({group,action})});return {status:r.status,body:await r.json()};
}
async function run(group,action,status=200){
 const r=await request(group,action);assert.equal(r.status,status,group+':'+action+' '+JSON.stringify(r.body));
 if(status===503)assert.deepEqual(r.body,{error:'FIXTURE_ANCHORED_CHECKPOINT_UNAVAILABLE'});return r.body;
}
async function restart(){await runtime.dispose();runtime=make();}
function states(s){return {anchor:JSON.parse(s.anchor),witness:JSON.parse(s.witness)};}
function operations(s){return {admission:s.admission,journal:s.journal,execution:s.execution};}
function frozen(s){
 const e=JSON.parse(s.execution),a=JSON.parse(s.admission),j=JSON.parse(s.journal);
 assert.equal(e.calls[0].state,'outstanding');assert.equal(e.barrier.proofDigest,null);
 assert.equal(a.state.leases[0].phase,'quarantined');assert.equal(j.pending,null);
}
try{
 await run('missing','apply',503);await run('missing','inspect',503);await run('missing','snapshot',503);
 const checkpoints=new Map(),plans=new Map();
 for(const g of ['normal','restore','race','rollback-execution','corrupt',...order.map(x=>'lost-'+x)]){
  assert.deepEqual(await run(g,'provision'),{ok:true});const s=await run(g,'snapshot');
  checkpoints.set(g,s);plans.set(g,await run(g,'plan'));assert.equal((await run(g,'inspect')).head.sequence,0);
 }
 await run('normal','provision',503);assert.deepEqual(await run('normal','snapshot'),checkpoints.get('normal'));
 for(const action of ['start','register','release','advance','reset','resume','swap'])await run('normal',action,503);
 for(const g of ['normal','restore']){
  const r=await run(g,'apply'),s=await run(g,'snapshot'),p=plans.get(g);
  assert.equal(r.code,'quarantined-frozen-not-dispatchable');assert.equal(r.head.sequence,1);
  assert.deepEqual(operations(s),p.successor);frozen(s);
  assert.deepEqual(states(s).anchor,states(s).witness);assert.equal(states(s).anchor.pending,null);
  assert.deepEqual((await run(g,'inspect')).head,r.head);await run(g,'apply',503);
 }
 pending=request('race','apply');void pending.catch(()=>{});
 const until=Date.now()+8000;while(!entered&&Date.now()<until)await new Promise(r=>setTimeout(r,10));assert.ok(entered,'anchor prepare hold not entered');
 const mid=await run('race','snapshot');assert.ok(states(mid).anchor.pending);assert.equal(states(mid).witness.pending,null);
 assert.deepEqual(operations(mid),operations(checkpoints.get('race')));
 await run('race','apply',503);await run('race','restore',503);release();
 const done=await pending;pending=undefined;assert.equal(done.status,200,JSON.stringify(done.body));frozen(await run('race','snapshot'));
 const stopped=new Map();
 for(const fault of order){
  const g='lost-'+fault,old=checkpoints.get(g),plan=plans.get(g);await run(g,'apply',503);
  const s=await run(g,'snapshot'),expected=operations(old);
  for(const k of ['execution','admission','journal'])if(order.indexOf(k)<=order.indexOf(fault))expected[k]=plan.successor[k];
  assert.deepEqual(operations(s),expected,fault);
  const {anchor,witness}=states(s);
  if(fault==='anchor:prepare'){assert.ok(anchor.pending);assert.equal(witness.pending,null);}
  else if(fault==='witness:advance'){assert.ok(anchor.pending);assert.equal(witness.pending,null);assert.equal(witness.head.sequence,1);}
  else if(fault==='anchor:advance'){assert.deepEqual(anchor,witness);assert.equal(anchor.pending,null);assert.equal(anchor.head.sequence,1);}
  else{assert.deepEqual(anchor,witness);assert.deepEqual(anchor.pending.successor.vector,plan.after);}
  stopped.set(g,s);
 }
 await run('rollback-execution','apply',503);
 const rolled=await run('rollback-execution','snapshot');
 assert.deepEqual(operations(rolled),operations(checkpoints.get('rollback-execution')));
 assert.deepEqual(states(rolled).anchor,states(rolled).witness);assert.ok(states(rolled).anchor.pending);stopped.set('rollback-execution',rolled);
 await run('corrupt','corrupt');const corrupt=await run('corrupt','snapshot');await run('corrupt','apply',503);stopped.set('corrupt',corrupt);
 const beforeRestore=await run('restore','snapshot');
 await run('restore','restore');
 const restored=await run('restore','snapshot');assert.deepEqual(operations(restored),operations(checkpoints.get('restore')));assert.equal(restored.witness,checkpoints.get('restore').witness);assert.equal(restored.anchor,beforeRestore.anchor);
 stopped.set('restore',restored);
 const committed=new Map();for(const g of ['normal','race'])committed.set(g,await run(g,'snapshot'));
 await restart();
 for(const [g,s] of [...committed,...stopped]){
  assert.deepEqual(await run(g,'snapshot'),s);await run(g,'apply',503);assert.deepEqual(await run(g,'snapshot'),s);
  if(g==='restore'||g==='corrupt'||g==='lost-anchor:prepare'||g==='lost-witness:advance')await run(g,'inspect',503);
  else assert.deepEqual(await run(g,'inspect'),states(s).witness);
 }
 console.log('ANCHORED CHECKPOINT DURABLE OBJECTS: five private SQLite records, prepared anchor contention, all seven lost acknowledgments, transaction rollback, stale non-anchor restore, restart and no mutation bypass passed');
}finally{release();if(pending)await Promise.allSettled([pending]);await runtime.dispose();rmSync(dir,{recursive:true,force:true});}
