// Actual local workerd + SQLite; independent synthetic verifier observes
// exact persisted snapshot. No external network or production proof.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json'),{Miniflare}=require('miniflare');
const dir=mkdtempSync(resolve(tmpdir(),'tw-execution-ledger-'));
const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const id=uid(1),barrierId=uid(9),proofDigest='b'.repeat(64);
const seen=[],denied=new Set(['unknown']);
let held=false,hold=null,release=()=>{};
const proofService=async request=>{
 try{
  const u=new URL(request.url);assert.equal(u.origin,'https://proof.fixture.invalid');assert.equal(u.pathname,'/verify');assert.equal(request.method,'POST');assert.equal(request.headers.get('authorization'),null);
  const {group,snapshot,snapshotDigest}=await request.json();
  assert.equal(snapshot.authorityId,id);assert.equal(snapshot.epoch,3);
  assert.equal(snapshot.scope.leaseId,uid(2));assert.equal(snapshot.scope.fence,5);assert.equal(snapshot.scope.principalId,uid(3));assert.equal(snapshot.scope.sessionId,uid(4));
  assert.deepEqual(snapshot.barrier,{id:barrierId,proofDigest:null});
  assert.equal(snapshotDigest,createHash('sha256').update(JSON.stringify(snapshot),'utf8').digest('hex'));
  seen.push({group,revision:snapshot.revision});
  if(group==='race'&&hold){held=true;await hold;}
  if(denied.has(group))return Response.json({error:'synthetic proof unavailable'},{status:503});
  return Response.json({authorityId:id,epoch:3,barrierId,snapshotDigest,proofDigest});
 }catch(e){console.error('EXECUTION LEDGER fixture proof failure',e);return Response.json({error:'fixture proof failure'},{status:503});}
};
const make=()=>new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'execution-ledger-do-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat'],cf:false,host:'127.0.0.1',durableObjects:{LEDGER:{className:'ExecutionLedgerFixture',useSQLite:true}},serviceBindings:{PROOF:proofService},durableObjectsPersist:dir});
let runtime=make();
async function request(group,action,extra={}){
 const r=await runtime.dispatchFetch('https://ci.invalid/fixture',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({group,action,...extra})});
 return {status:r.status,body:await r.json()};
}
async function run(group,action,extra={},status=200){
 const r=await request(group,action,extra);assert.equal(r.status,status,JSON.stringify(r.body));if(status===503)assert.deepEqual(r.body,{error:'FIXTURE_EXECUTION_UNAVAILABLE'});return r.body;
}
async function restart(){await runtime.dispose();runtime=make();}
let pending;
try{
 await run('missing','inspect',{},503);
 for(const g of ['normal','rollback','lost','freeze-lost','proof-lost','race','unknown','corrupt']){
  assert.deepEqual(await run(g,'provision'),{ok:true});
  assert.equal((await run(g,'register')).revision,1);
 }
 await run('normal','provision',{},503);
 const concurrent=await Promise.all([request('normal','start'),request('normal','start')]);
 assert.deepEqual(concurrent.map(x=>x.status).sort(),[200,503]);
 assert.equal((await run('normal','inspect')).calls.length,1);
 await run('normal','start',{sequence:2},503);
 await run('normal','observe',{variant:'fence'},503);
 await run('normal','observe',{variant:'session'},503);
 await run('normal','observe');
 await run('normal','start',{sequence:2});
 await run('normal','observe',{sequence:2});
 await run('normal','freeze');
 await run('normal','start',{sequence:3},503);
 await run('rollback','start',{fault:'before'},503);
 await run('lost','start',{fault:'after'},503);
 await run('freeze-lost','start');
 await run('freeze-lost','freeze',{fault:'after'},503);
 await run('proof-lost','freeze');
 await run('proof-lost','certify',{fault:'before'},503);
 assert.equal((await run('proof-lost','inspect')).barrier.proofDigest,null);
 await run('proof-lost','certify',{fault:'after'},503);
 await run('unknown','start');await run('unknown','observe',{outcome:'unknown'});
 await run('unknown','start',{sequence:2},503);
 await run('unknown','freeze');await run('unknown','certify',{},503);
 await run('corrupt','corrupt');await run('corrupt','inspect',{},503);
 await restart();
 assert.equal((await run('rollback','inspect')).calls.length,0);
 assert.equal((await run('rollback','start')).calls[0].state,'outstanding');
 assert.equal((await run('lost','inspect')).calls[0].state,'outstanding');
 await run('lost','start',{},503);await run('lost','start',{sequence:2},503);
 assert.deepEqual((await run('freeze-lost','inspect')).barrier,{id:barrierId,proofDigest:null});
 await run('freeze-lost','start',{sequence:2,now:100000},503);
 assert.equal((await run('proof-lost','inspect')).barrier.proofDigest,proofDigest);
 await run('proof-lost','certify',{},503);
 await run('proof-lost','start',{},503);
 await run('unknown','certify',{},503);
 await run('corrupt','start',{},503);
 // A late observation changes the persisted snapshot during an outstanding
 // independent proof. The DO must not certify the old snapshot.
 await run('race','start');await run('race','freeze');
 hold=new Promise(r=>{release=r;});
 pending=request('race','certify');void pending.catch(()=>{});
 const until=Date.now()+8000;
 while(!held&&Date.now()<until)await new Promise(r=>setTimeout(r,10));
 assert.ok(held,'proof must reach the independent service');
 await run('race','observe');
 release();hold=null;
 assert.equal((await pending).status,503);pending=undefined;
 assert.equal((await run('race','inspect')).barrier.proofDigest,null);
 const certs=await Promise.all([request('race','certify'),request('race','certify')]);
 assert.deepEqual(certs.map(x=>x.status).sort(),[200,503]);
 const final=await run('race','inspect');assert.equal(final.barrier.proofDigest,proofDigest);
 assert.equal(final.calls[0].state,'acknowledged');
 await run('race','start',{sequence:2},503);
 await restart();assert.deepEqual(await run('race','inspect'),final);
 await run('race','start',{sequence:2,now:100000},503);
 assert.equal((await run('normal','inspect')).barrier.id,barrierId);
 await run('missing','inspect',{},503);
 assert.ok(seen.some(x=>x.group==='race'));
 console.log('EXECUTION LEDGER DURABLE OBJECT: exact intent contention, rollback/lost acknowledgment, nonexpiring freeze, stale proof race, corrupt state and restart passed');
}finally{release();if(pending)await pending.catch(()=>{});await runtime.dispose();rmSync(dir,{recursive:true,force:true});}
