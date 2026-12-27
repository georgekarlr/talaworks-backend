import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {intakePolicy} from '../src/workers/intake-policy.ts';

test('case activity passes only public timeline fields on opt-in',async()=>{
 const origin='https://talaworks.ceintelly.com',org=id(),group=id(),sid=id();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 for(const k of ['API','PUBLIC_API','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING'])env['TALAWORKS_WORKER_'+k+'_REVIEWED']='true';
 const identity={organizationId:org,groupId:group,submissionId:sid};
 const now=new Date().toISOString(),entry={access:'read',id:sid,receipt:id(),version:1,group:'Group',title:'Application',
  application:1,stage:2,attempt:2,kind:'retry',time:now,state:'in_review',events:[{state:'in_review',time:now}]};
 const project=async timeline=>{
  const req=new Request('https://talaworks-api.ceintelly.com/api/v1/case-activity',{method:'POST',
   headers:{origin,'cf-connecting-ip':'192.0.2.4','content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',authorization:'Bearer '+id()},
   body:JSON.stringify({...identity,action:'read',timeline})});
  const result=await intakePolicy(req,env,async()=>Response.json({...identity,revision:1,visits:[],messages:[],
    timeline:{earlier:false,later:false,items:[{access:'none',title:'private',id:id()},
     {...entry,answers:'private',events:[{...entry.events[0],actor:'private'}]}]}}));
  assert.equal(result.status,200);
  return (await result.json()).timeline;
 };
 assert.equal(await project(),undefined);
 assert.deepEqual(await project('staff'),{earlier:false,later:false,items:[{access:'none'},entry]});
});
