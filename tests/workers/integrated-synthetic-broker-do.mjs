import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const dir=mkdtempSync(resolve(tmpdir(),'tw-synthetic-broker-'));
const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0'),id=uid(100),barrierId=uid(9),h='a'.repeat(64),j='b'.repeat(64);
const effects=new Map(),proofs=new Map(),sealed=new Map(),approvals=new Map(),active=new Set(),holds=new Map(),entered=new Set();
function hold(key){let release;const wait=new Promise(r=>{release=r;});holds.set(key,{wait,release});}
function release(key){holds.get(key)?.release();holds.delete(key);}
async function waitEntered(key){const until=Date.now()+8000;while(!entered.has(key)&&Date.now()<until)await new Promise(r=>setTimeout(r,10));assert.ok(entered.has(key),'synthetic hold not entered: '+key);}
const synthetic=async req=>{
 try{
  const u=new URL(req.url);assert.equal(u.origin,'https://synthetic.fixture.invalid');assert.equal(req.method,'POST');assert.equal(req.headers.get('authorization'),null);
  const {group,body}=await req.json(),action=u.pathname.slice(1),key=group+':'+action;
  if(action==='entry'){
   assert.equal(group,'entry');assert.deepEqual(body,{sequence:1,intentDigest:h});entered.add(key);await holds.get(key)?.wait;return Response.json({ok:true});
  }
  if(action==='effect'){
   const {call,snapshot}=body;assert.equal(snapshot.authorityId,id);assert.equal(snapshot.epoch,3);assert.equal(snapshot.scope.leaseId,uid(1));assert.equal(snapshot.scope.fence,1);
   assert.equal(snapshot.scope.principalId,uid(2));assert.equal(snapshot.scope.sessionId,uid(3));
   assert.equal(snapshot.barrier,null);assert.deepEqual(snapshot.calls.at(-1),{sequence:call.sequence,intentDigest:h,state:'outstanding',resultDigest:null});
   const count=effects.get(group)??0;assert.equal(call.sequence,count+1);effects.set(group,count+1);
   active.add(group);entered.add(key);try{await holds.get(key)?.wait;}finally{active.delete(group);}
   if(group==='unknown')return Response.json({error:'synthetic uncertain'},{status:503});
   return Response.json({digest:j});
  }
  if(action==='approve'){
   assert.equal(active.has(group),false);
   const {evidence,lease,variant}=body;
   assert.ok(['exact','deny','lost'].includes(variant));
   assert.deepEqual(evidence,sealed.get(group));
   assert.deepEqual(lease,{leaseId:uid(1),fence:1,principalId:uid(2),sessionId:uid(3),kind:'write',expiresAt:1100,phase:'quarantined'});
   approvals.set(group,(approvals.get(group)??0)+1);
   entered.add(key);await holds.get(key)?.wait;
   return Response.json({approved:variant!=='deny'});
  }
  assert.equal(action,'proof');assert.equal(active.has(group),false);
  const {snapshot,snapshotDigest}=body;assert.equal(snapshot.authorityId,id);assert.equal(snapshot.epoch,3);assert.equal(snapshot.scope.leaseId,uid(1));assert.equal(snapshot.scope.fence,1);
  assert.deepEqual(snapshot.barrier,{id:barrierId,proofDigest:null});
  assert.equal(snapshotDigest,createHash('sha256').update(JSON.stringify(snapshot),'utf8').digest('hex'));
  proofs.set(group,(proofs.get(group)??0)+1);
  if(group!=='effect'&&group!=='normal')return Response.json({error:'proof denied'},{status:503});
  assert.ok(snapshot.calls.length>0&&snapshot.calls.every(c=>c.state==='acknowledged'));
  const certified={...snapshot,revision:snapshot.revision+1,clock:100,barrier:{id:barrierId,proofDigest:j}};
  sealed.set(group,{scope:snapshot.scope,barrierId,revision:certified.revision,snapshotDigest:createHash('sha256').update(JSON.stringify(certified),'utf8').digest('hex'),proofDigest:j});
  return Response.json({authorityId:id,epoch:3,barrierId,snapshotDigest,proofDigest:j});
 }catch(e){console.error('SYNTHETIC BROKER fixture evidence failure',e);return Response.json({error:'fixture evidence failure'},{status:503});}
};
const make=()=>new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'synthetic-broker-do-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat'],cf:false,host:'127.0.0.1',durableObjects:{BROKER:{className:'SyntheticBrokerFixture',useSQLite:true},ADMISSION:{className:'BrokerAdmissionFixture',useSQLite:true},JOURNAL:{className:'BrokerJournalFixture',useSQLite:true}},serviceBindings:{SYNTHETIC:synthetic},durableObjectsPersist:dir});
let runtime=make();
async function request(group,action){const r=await runtime.dispatchFetch('https://ci.invalid/fixture',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({group,action})});return {status:r.status,body:await r.json()};}
async function run(group,action,status=200){const r=await request(group,action);assert.equal(r.status,status,JSON.stringify(r.body));if(status===503)assert.deepEqual(r.body,{error:'FIXTURE_BROKER_UNAVAILABLE'});return r.body;}
const pending=new Set();
function begin(group,action){const p=request(group,action);pending.add(p);void p.catch(()=>{});return p;}
async function finished(p,status){const r=await p;pending.delete(p);assert.equal(r.status,status,JSON.stringify(r.body));return r.body;}
async function restart(){await runtime.dispose();runtime=make();}
try{
 await run('missing','register',503);
 for(const g of ['normal','entry','effect','lost','unknown','freeze-lost','quarantine']){
  assert.deepEqual(await run(g,'provision'),{ok:true});assert.equal((await run(g,'activate')).code,'begun');
  assert.deepEqual(await run(g,'register'),{code:'registered'});
  await run(g,'register',503);
 }
 assert.deepEqual(await run('normal','exercise'),{code:'synthetic-observed',sequence:1});
 assert.deepEqual(await run('normal','exercise'),{code:'synthetic-observed',sequence:2});
 assert.equal(effects.get('normal'),2);
 await run('normal','freeze');await run('normal','certify');await run('normal','exercise',503);
 hold('entry:entry');const delayed=begin('entry','exercise');await waitEntered('entry:entry');
 const freezing=begin('entry','freeze');
 const until=Date.now()+8000;let seen=false;
 while(!seen&&Date.now()<until){seen=(await run('entry','freezeSeen')).seen;if(!seen)await new Promise(r=>setTimeout(r,10));}
 assert.ok(seen);await run('entry','exercise',503);release('entry:entry');
 await finished(delayed,503);await finished(freezing,200);
 assert.equal(effects.get('entry')??0,0);assert.equal((await run('entry','inspect')).calls[0].state,'outstanding');
 await run('entry','certify',503);
 hold('effect:effect');const executing=begin('effect','exercise');await waitEntered('effect:effect');
 await run('effect','exercise',503);await run('effect','freeze');
 assert.equal((await run('effect','inspect')).calls[0].state,'outstanding');
 await run('effect','certify',503);assert.equal(proofs.get('effect')??0,0);
 release('effect:effect');await finished(executing,503);
 assert.equal((await run('effect','inspect')).calls[0].state,'acknowledged');
 await run('effect','certify');assert.equal(proofs.get('effect'),1);await run('effect','exercise',503);
 await run('lost','exercise',503);assert.equal(effects.get('lost')??0,0);
 assert.equal((await run('lost','inspect')).calls[0].state,'outstanding');await run('lost','freeze');
 await run('unknown','exercise',503);assert.equal(effects.get('unknown'),1);
 assert.equal((await run('unknown','inspect')).calls[0].state,'unknown');await run('unknown','freeze');await run('unknown','certify',503);
 await run('freeze-lost','freeze',503);await run('freeze-lost','exercise',503);
 assert.equal((await run('quarantine','quarantine')).code,'quarantined');await run('quarantine','exercise',503);
 assert.equal((await run('quarantine','inspect')).calls.length,0);assert.equal(effects.get('quarantine')??0,0);
 const snapshots=new Map();
 for(const g of ['normal','entry','effect','lost','unknown','freeze-lost','quarantine']){
  snapshots.set(g,await run(g,'inspect'));
  assert.deepEqual(await run(g,'capacity'),{storage:1,cleanup:0,quarantined:g==='quarantine'?1:0});
  assert.equal((await run(g,'journal')).pending,false);
 }
 await restart();
 for(const [g,s] of snapshots){
  assert.deepEqual(await run(g,'inspect'),s);await run(g,'exercise',503);await run(g,'register',503);
  assert.deepEqual(await run(g,'inspect'),s);
  assert.equal((await run(g,'capacity')).storage,1);
 }
 assert.deepEqual([...effects.entries()].sort(),[['effect',1],['normal',2],['unknown',1]]);
 console.log('SYNTHETIC BROKER DURABLE OBJECTS: prepared active lease, delayed entry freeze, held effect, late observation, lost acknowledgments, quarantine and no owner replay after restart passed');
 // Recovery is explicit and cannot rely on a live broker instance.
 for(const g of ['normal','effect','entry','lost','unknown','freeze-lost']){
  assert.equal((await run(g,'quarantine')).code,'quarantined');
  assert.deepEqual(await run(g,'capacity'),{storage:1,cleanup:0,quarantined:1});
  assert.equal((await run(g,'reuse')).code,'conflict');
 }
 for(const g of ['entry','lost','unknown','freeze-lost','quarantine']){
  await run(g,'sealed',503);await run(g,'reconcile',503);
  assert.equal(approvals.get(g)??0,0);
  assert.deepEqual(await run(g,'capacity'),{storage:1,cleanup:0,quarantined:1});
 }
 for(const g of ['normal','effect']){
  assert.deepEqual(await run(g,'sealed'),sealed.get(g));
  assert.deepEqual(await run(g,'reconcile-fence'),{code:'conflict'});
  assert.deepEqual(await run(g,'reconcile-ordinary'),{code:'invalid_phase'});
  assert.equal(approvals.get(g)??0,0);
 }
 await run('normal','reconcile-deny',503);assert.equal(approvals.get('normal'),1);
 assert.deepEqual(await run('normal','capacity'),{storage:1,cleanup:0,quarantined:1});
 // Wait for the exact independent approval request; the first denied
 // request already entered this service, so clear the diagnostic marker.
 entered.delete('normal:approve');hold('normal:approve');
 const recovering=begin('normal','reconcile');await waitEntered('normal:approve');
 await run('normal','reconcile',503);await run('normal','reuse',503);
 await run('normal','exercise',503);await run('normal','register',503);
 assert.deepEqual(await run('normal','sealed'),sealed.get('normal'));
 assert.deepEqual(await run('normal','capacity'),{storage:1,cleanup:0,quarantined:1});
 release('normal:approve');assert.deepEqual(await finished(recovering,200),{code:'released'});
 assert.equal(approvals.get('normal'),2);
 // Journal advance committed, but its acknowledgment is lost before
 // the prepared authority can return a release result.
 await run('effect','reconcile-lost',503);assert.equal(approvals.get('effect'),1);
 for(const g of ['normal','effect']){
  assert.deepEqual(await run(g,'capacity'),{storage:0,cleanup:0,quarantined:0});
  assert.equal((await run(g,'journal')).pending,false);
  assert.deepEqual(await run(g,'sealed'),sealed.get(g));
 }
 await restart();
 for(const g of ['normal','effect']){
  assert.deepEqual(await run(g,'capacity'),{storage:0,cleanup:0,quarantined:0});
  assert.deepEqual(await run(g,'reconcile'),{code:'absent'});
  assert.deepEqual(await run(g,'sealed'),sealed.get(g));
  const next=await run(g,'reuse');assert.equal(next.code,'granted');assert.equal(next.lease.fence,2);
  assert.deepEqual(await run(g,'reconcile'),{code:'conflict'});
  await run(g,'register',503);await run(g,'exercise',503);
  assert.deepEqual(await run(g,'sealed'),sealed.get(g));
  assert.deepEqual(await run(g,'capacity'),{storage:1,cleanup:0,quarantined:0});
  assert.equal((await run(g,'journal')).pending,false);
 }
 assert.equal(approvals.get('normal'),2);assert.equal(approvals.get('effect'),1);
 assert.deepEqual([...effects.entries()].sort(),[['effect',1],['normal',2],['unknown',1]]);
 console.log('SEALED SYNTHETIC RECOVERY DURABLE OBJECTS: exact approval, denied and competing release, lost journal acknowledgment, restart, new fence and old owner denial passed');
}finally{for(const key of holds.keys())release(key);await Promise.allSettled([...pending]);await runtime.dispose();rmSync(dir,{recursive:true,force:true});}
