import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {Miniflare} from 'miniflare';
import {checkRoutes} from '../stage-activity/check.mjs';
import {readBaseline,assemble,inventory} from './assemble.mjs';

const [dir,manifestPath,observedVersion]=process.argv.slice(2);
if(!dir||!manifestPath||!observedVersion)throw Error('Supply private module directory, reviewed manifest and independently observed active version');
const manifest=JSON.parse(readFileSync(manifestPath,'utf8'));
assert.equal(manifest.runtime.compatibilityDate,'2026-07-30');
assert.deepEqual(manifest.runtime.flags,['nodejs_compat','enable_nodejs_http_server_modules']);
assert.deepEqual(manifest.runtime.handlers,['fetch','scheduled']);
const baseline=readBaseline(dir,manifest,observedVersion);
const candidate=await assemble(baseline,manifest);
assert.deepEqual(await assemble(baseline,manifest),candidate);
console.log('PASS two builds, 25 verified modules, four replacements');

async function checkPackage(files,checks={}){
  const temporary=mkdtempSync(join(tmpdir(),'talaworks-local-'));
  try{
    for(const [name,data] of Object.entries(files)){
      writeFileSync(join(temporary,name),data,{mode:0o600,flag:'wx'});
    }
    await checkRoutes(Miniflare,temporary,{entry:manifest.entry,...checks});
  }finally{
    rmSync(temporary,{recursive:true,force:true});
  }
}

const actor=randomUUID(),org=randomUUID(),group=randomUUID(),task=randomUUID();
const rpc='/rest/v1/rpc/tw_group_dashboard_v1';
function fixture(url,input){
  if(!url.endsWith(rpc)||input.action!=='queue')return;
  return Response.json({
    action:'queue',organizationId:org,groupId:group,revision:1,self:actor,role:'Viewer',page:0,
    cases:[{id:task,mine:false,readOnly:true}],loads:['internal'],history:['internal'],
    candidates:['internal'],targets:['internal'],fields:['internal']
  });
}
async function verify({mf,origin,api,database,requests}){
  const bearer='Bearer '+randomUUID();
  const post=(url,origin,data)=>mf.dispatchFetch(url,{
    method:'POST',headers:{origin,authorization:bearer,'content-type':'application/json',
      'x-talaworks-contract':'2026-11-30.v1','cf-connecting-ip':'192.0.2.9'},
    body:JSON.stringify(data)
  });
  const queue=expectedActor=>post(api+'group-dashboard',origin,{
    action:'queue',organizationId:org,groupId:group,submissionId:task,expectedActor
  });
  assert.equal((await queue(null)).status,400);
  assert.deepEqual(requests,[]);
  const different=await queue(randomUUID());
  assert.equal(different.status,503);
  assert.deepEqual(await different.json(),{error:'SERVICE_UNAVAILABLE'});
  const response=await queue(actor);
  assert.equal(response.status,200);
  const row=await response.json();
  assert.equal(row.self,actor);
  assert.equal(row.cases[0].id,task);
  assert.deepEqual([row.loads,row.history,row.candidates],[[],[],[]]);
  assert.ok(!('targets' in row)&&!('fields' in row));
  assert.deepEqual(requests,[database+rpc,database+rpc]);
  console.log('PASS packaged queue actor check and read-only task scope');
  requests.length=0;
  const app='https://talaworks.ceintelly.com';
  const rejected=await post(app+'/ceintelly-qrph',app,{action:'terms',org,orderId:'invalid'});
  assert.equal(rejected.status,400);
  assert.deepEqual(requests,[]);
  console.log('PASS packaged renewal input rejection before provider lookup');
}
await checkPackage(candidate,{fixture,verify});
console.log('Starting the unmodified predecessor in a fresh local runtime');
const rollback=readBaseline(dir,manifest,observedVersion);
assert.deepEqual(inventory(rollback),inventory(baseline));
await checkPackage(rollback);
console.log('PASS local predecessor restart and legacy routes. No deployment performed.');
