import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {once} from 'node:events';
import {createApp} from '../src/http/app.ts';
import {ApiError} from '../src/http/gateway.ts';

const origin='https://fixture.invalid', token=randomUUID();
const org=randomUUID(), group=randomUUID(), actor=randomUUID();
const staff={role:'staff',organizationId:org,assignmentAlerts:true};
const list={action:'list',audience:staff,page:0,filter:'action',includeAuthors:true,includeApplicant:true,mailPrefs:true};
const base={organizationId:org,groupId:group};
const queue={...base,action:'queue',expectedActor:actor,bucket:'mine',page:0};
const time='2026-12-29';
const agenda={...base,action:'agenda',groupRevision:1,day:time};
const analytics={...base,action:'analytics',groupRevision:1,start:time,end:time};
const center='action-center', panel='group-dashboard';
async function server(t, options={}) {
  const calls=[];
  const gateway={
    async verify(key) {
      if(key!==token) throw new ApiError(401,'SIGN_IN_REQUIRED');
      return {id:actor};
    },
    async rpc(name,key,{p_input:p}) {
      calls.push({name,key,p});
      if(options.reject)throw new ApiError(403,'ACCESS_DENIED');
      if(name==='tw_action_center_v1'){
        const items=p.action==='count'?[]:[{audience:p.audience.role,organizationId:org,groupId:group,
          staff:{relation:'assigned_to',person:{kind:'staff',name:'Fixture',private:'hidden'}},
          applicant:'Applicant',private:'hidden'}];
        return {items,unread:1,newCount:1,email:['staff.applications'],private:'hidden',...options.override};
      }
      const row={...base,revision:1,action:p.action,private:'hidden'};
      if(p.action==='queue')return {...row,role:'Viewer',self:actor,cases:[],page:0,
        history:['hidden'],candidates:['hidden'],fields:['hidden'],loads:['hidden'],...options.override};
      if(p.action==='agenda')return {...row,day:time,entries:[],...options.override};
      return {...row,report:{scope:'group',start:time,end:time,private:'hidden'},...options.override};
    },
  };
  const app=createApp({allowedOrigin:origin,groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,
    dataIntakeEnabled:true,dataProcessingEnabled:true,dashboardReadsEnabled:true,...options.config},
    async()=>{throw Error('No external HTTP')},undefined,undefined,{gateway,credentials:null});
  app.listen(0,'127.0.0.1');
  await once(app,'listening');
  t.after(()=>{app.close();app.closeAllConnections();});
  const send=async(path,body,headers={})=>{
    const response=await fetch('http://127.0.0.1:'+app.address().port+'/api/v1/'+path,{
      method:'POST',headers:{origin,authorization:'Bearer '+token,'x-talaworks-contract':'2026-11-30.v1',
        'content-type':'application/json',...headers},body:JSON.stringify(body),signal:AbortSignal.timeout(5000)});
    assert.equal(response.headers.get('cache-control'),'no-store');
    const value=await response.json();
    assert.ok(!JSON.stringify(value).includes('hidden'));
    return {status:response.status,value};
  };
  return {calls,send};
}
test('dashboard reads run concurrently with caller credentials and isolated response fields',async t=>{
  const {calls,send}=await server(t);
  const results=await Promise.all([send(center,list),send(center,{action:'count',audience:staff}),
    send(panel,queue),send(panel,agenda),send(panel,analytics)]);
  assert.deepEqual(results.map(x=>x.status),[200,200,200,200,200]);
  assert.equal(results[0].value.items[0].staff.person.name,'Fixture');
  assert.equal(results[0].value.mailReady,false);
  assert.equal(results[1].value.unread,1);
  assert.deepEqual(results[2].value.loads,[]);
  assert.deepEqual(results[3].value.entries,[]);
  assert.equal(results[4].value.report.start,time);
  assert.equal(calls.length,5);
  assert.ok(calls.every(c=>c.key===token&&!('includeAuthors' in c.p)&&!('includeApplicant' in c.p)));
  assert.equal(calls.filter(c=>c.name==='tw_action_center_v1').length,2);
  assert.equal(calls.filter(c=>c.name==='tw_group_dashboard_v1').length,3);
});
test('no default enablement or data flag bypass',async t=>{
  for(const config of [{dashboardReadsEnabled:undefined},{dataProcessingEnabled:false},{dataIntakeEnabled:false}]){
    const {calls,send}=await server(t,{config});
    assert.equal((await send(center,list)).status,503);
    assert.equal(calls.length,0);
  }
});
test('denies unrelated origins, missing contracts, invalid sessions, mutations and task detail',async t=>{
  const {calls,send}=await server(t);
  assert.equal((await send(center,list,{origin:'https://elsewhere.invalid'})).status,403);
  assert.equal((await send(center,list,{'x-talaworks-contract':''})).status,400);
  assert.equal((await send(center,list,{authorization:'Bearer '+randomUUID()})).status,401);
  for(const action of ['settings','read','read_all']) assert.equal((await send(center,{...list,action})).status,400);
  for(const action of ['publish','storage','assign']) assert.equal((await send(panel,{...queue,action})).status,400);
  assert.equal((await send(panel,{...queue,expectedActor:randomUUID()})).status,403);
  assert.equal((await send(panel,{...queue,submissionId:randomUUID()})).status,400);
  assert.equal((await send(center,{...list,audience:{role:'staff'}})).status,400);
  assert.equal(calls.length,0);
});
test('fails closed on a mismatched scope, actor, revision or task visibility',async t=>{
  for (const [path,body,override] of [
    [center,list,{items:[{audience:'applicant'}]}],
    [center,list,{items:[{audience:'staff',organizationId:randomUUID()}]}],
    [center,list,{email:['applicant.files']}],
    [panel,queue,{self:randomUUID()}],
    [panel,queue,{cases:[{id:randomUUID(),mine:false,readOnly:false}]}],
    [panel,agenda,{revision:2}],[panel,analytics,{groupId:randomUUID()}]
  ]) {
    const {send}=await server(t,{override});
    assert.equal((await send(path,body)).status,503);
  }
});
test('database denials remain denials',async t=>{
  const {send}=await server(t,{reject:true});
  assert.equal((await send(panel,queue)).status,403);
});

test('the per-principal throttle limits repeated reads without a write or retry',async t=>{
  const {send,calls}=await server(t);
  for(let i=0;i<30;i++)assert.equal((await send(center,list)).status,200);
  assert.equal((await send(center,list)).status,429);
  assert.equal(calls.length,30);
});
