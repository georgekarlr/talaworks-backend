// Execute the production Web Request handler in process. No outgoing fetch.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
import {intakePolicy} from '../src/workers/intake-policy.ts';
import {classify} from '../src/ops/service-monitor.mjs';

const origin='https://dashboard.fixture.invalid';
const env={
  FRONTEND_ORIGIN:origin, SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',
  TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})},
};
for (const flag of ['API','PUBLIC_API','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING'])
  env['TALAWORKS_WORKER_'+flag+'_REVIEWED']='true';

async function exercise(action,mode='ok') {
  const organizationId=randomUUID(), groupId=randomUUID(), actor=randomUUID();
  const base={organizationId,groupId,action,groupRevision:1};
  const time='2026-12-29';
  const center=action==='list';
  const payload=center
    ? {action,audience:{role:'staff',organizationId,assignmentAlerts:true},filter:'action',page:0}
    : action==='queue' ? {...base,page:0,expectedActor:actor}
    : action==='agenda' ? {...base,day:time} : {...base,start:time,end:time};
  const path=center?'action-center':'group-dashboard';
  const auth='Bearer '+randomUUID();
  const rpc=center?'tw_action_center_v1':'tw_group_dashboard_v1';
  const req=new Request('https://talaworks-api.ceintelly.com/api/v1/'+path,{
    method:'POST',headers:{origin,authorization:auth,'cf-connecting-ip':'192.0.2.10',
      'x-talaworks-contract':'2026-11-30.v1','content-type':'application/json'},
    body:JSON.stringify(payload),
  });
  let calls=0, checked=false;
  const response=await intakePolicy(req,env,async(url,options)=>{
    calls++;
    assert.equal(url,env.SUPABASE_URL+'/rest/v1/rpc/'+rpc);
    assert.equal(options.headers.authorization,auth);
    assert.deepEqual(JSON.parse(options.body),{p_input:payload});
    assert.equal(options.redirect,'manual');
    checked=true;
    if (mode==='timeout') throw new DOMException('local fixture','TimeoutError');
    if (mode==='denied') return Response.json({code:'42501'},{status:403});
    await delay(45);
    const data={...base,revision:1,internal:'fixture-only'};
    if (center) return Response.json({unread:1,items:[{organizationId,groupId,kind:'message',
      audience:'staff',submissionId:actor,internal:'fixture-only'}]});
    if (action==='queue') return Response.json({...data,page:0,self:actor,role:'Owner',cases:[]});
    if (action==='agenda') return Response.json({...data,day:time,entries:[]});
    return Response.json({...data,report:{scope:'group',start:time,end:time}});
  });
  assert.ok(checked);
  assert.equal(calls,1);
  assert.equal(response.headers.get('cache-control'),'no-store');
  assert.equal(response.status,mode==='denied'?403:mode==='timeout'?503:200);
  const body=await response.json();
  assert.ok(!JSON.stringify(body).includes('fixture-only'));
  if(mode==='ok'){
    const row=center?body.items[0]:body;
    assert.equal(row.organizationId,organizationId);
    assert.equal(row.groupId,groupId);
    if(center) assert.equal(row.submissionId,actor);
    else assert.equal(row.action,action);
    if(action==='queue') assert.equal(row.self,actor);
  }
  return response.status;
}
const actions=['queue','agenda','analytics','list'];
for (const concurrentViews of [1,4,16]) {
  const start=performance.now(),samples=[];
  await Promise.all(Array.from({length:concurrentViews}, async()=>{
    for(let i=0;i<8;i++){
      const t=performance.now();
      await Promise.all(actions.map(action=>exercise(action)));
      samples.push(performance.now()-t);
    }
  }));
  samples.sort((a,b)=>a-b);
  console.log(JSON.stringify({concurrentViews,calls:samples.length*4,
    elapsedMs:Math.round(performance.now()-start),batchP95Ms:Math.round(samples[Math.ceil(samples.length*.95)-1])}));
}
const statuses=await Promise.all(actions.map(action=>exercise(action,'timeout')));
const denied=await exercise('list','denied');
const recovered=await Promise.all(actions.map(action=>exercise(action)));
const signals=rows=>classify({serverErrors:rows.filter(s=>s>=500).length,slowRequests:0,failures:0});
assert.deepEqual(signals(statuses),['http_5xx']);
assert.deepEqual(signals([denied]),[]);
assert.deepEqual(signals(recovered),[]);
console.log(JSON.stringify({statuses,denied,recovered}));
