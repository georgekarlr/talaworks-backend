import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {staffProfileRequest} from '../deployment/ceintelly/account-request.mjs';
import {intakePolicy} from '../src/workers/intake-policy.ts';

test('only authenticated Action Center commands and public notice fields cross the Worker',async()=>{
 const origin='https://talaworks.ceintelly.com',org=id(),group=id(),sid=id();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 for(const k of ['API','PUBLIC_API','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING'])env['TALAWORKS_WORKER_'+k+'_REVIEWED']='true';
 const body={action:'list',filter:'all',audience:'staff',page:0};
 let calls=0;
 async function send(input,token=true,extra=[]){
  const request=new Request('https://talaworks-api.ceintelly.com/api/v1/action-center',{method:'POST',
   headers:{origin,'cf-connecting-ip':'192.0.2.4','content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',
    ...(token?{authorization:'Bearer '+id()}:{})},body:JSON.stringify(input)});
  return intakePolicy(request,env,async(url,options)=>{
   calls++;
   assert.equal(url,env.SUPABASE_URL+'/rest/v1/rpc/tw_action_center_v1');
   const {includeAuthors,includeApplicant,...command}=input;
   assert.deepEqual(JSON.parse(options.body),{p_input:command});
   const staff={relation:'assigned_to',person:{kind:'staff',name:'Ana Torres',private:'secret',details:{position:'Officer',private:'secret'}}};
   return Response.json({unread:1,mailReady:true,email:['staff.messages'],privateData:'secret',items:[{kind:'message',submissionId:sid,body:'secret',author_id:id(),staff,...(typeof input.audience==='object'?{audience:input.audience.role,organizationId:org}:includeApplicant?{applicant:'Kai Santos · 1234567890',audience:input.audience}:{})},...extra]});
  });
 }
 assert.equal((await send(body,false)).status,401);
 assert.equal((await send({...body,viewer:id()})).status,400);
 assert.equal(calls,0);
 const response=await send(body);
 assert.equal(response.status,200);
 assert.equal(response.headers.get('cache-control'),'no-store');
 assert.deepEqual(await response.json(),{unread:1,items:[{kind:'message',submissionId:sid}]});
 assert.equal(calls,1);
 assert.equal((await send({...body,to:'external@example.test'})).status,400);
 for (const audience of [{role:'applicant'},{role:'staff',organizationId:org}]){
  assert.equal((await send({...body,audience})).status,200);
  assert.equal((await send({action:'count',audience})).status,200);
 }
 const scoped={...body,audience:{role:'staff',organizationId:org},includeApplicant:true};
 for(const extra of [{audience:'staff',organizationId:id()},{audience:'applicant',organizationId:org},
   {audience:'staff'},null]){
  const mixed=await send(scoped,true,[extra]);
  assert.equal(mixed.status,503);
  assert.equal(mixed.headers.get('cache-control'),'no-store');
  assert.doesNotMatch(await mixed.text(),/items|unread|submissionId/);
 }
 const applicant={...body,audience:{role:'applicant'}};
 assert.equal((await send(applicant,true,[{audience:'staff',organizationId:org}])).status,503);
 const prefs={...body,mailPrefs:true};
 assert.equal((await (await send(prefs)).json()).mailReady,false);
 Object.assign(env,{SMTP_HOST:'smtp.example.test',SMTP_FROM:'notify@example.test',SMTP_PORT:'465',SMTP_USER:'user',SMTP_PASSWORD:'secret'});
 const ready=await (await send(prefs)).json();
 assert.equal(ready.mailReady,true);
 for(const audience of ['staff','applicant']){
  const page=await (await send({...prefs,audience,includeApplicant:true})).json();
  assert.equal(page.items[0].applicant,audience==='staff'?'Kai Santos · 1234567890':undefined);
 }
 const named=await (await send({...prefs,includeAuthors:true})).json();
 assert.deepEqual(named.items[0].staff,{relation:'assigned_to',person:{kind:'staff',name:'Ana Torres',details:{position:'Officer'}}});
 assert.deepEqual(ready.email,['staff.messages']);
 assert.ok(!JSON.stringify(ready).includes('secret'));
});

test('workload writes require confirmation and only managers and owners receive the pool', async()=>{
 const origin='https://talaworks.ceintelly.com',organizationId=id(),groupId=id();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 for(const k of ['API','PUBLIC_API','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING'])env['TALAWORKS_WORKER_'+k+'_REVIEWED']='true';
 const workload={enabled:true,roster:[{id:id(),capacity:10}],cover:[]};
 let calls=0;
 async function send(action,confirm,role='Owner'){
  const input={organizationId,groupId,groupRevision:2,action,confirm,
   ...action==='agenda'?{day:'2027-01-01'}:action==='analytics'?{start:'2026-12-01',end:'2026-12-10'}:{}};
  const request=new Request('https://talaworks-api.ceintelly.com/api/v1/group-dashboard',{method:'POST',
   headers:{origin,'cf-connecting-ip':'192.0.2.4','content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',
    authorization:'Bearer '+id()},body:JSON.stringify(input)});
  return intakePolicy(request,env,async(url,options)=>{
   calls++;
   assert.equal(url,env.SUPABASE_URL+'/rest/v1/rpc/tw_group_dashboard_v1');
   assert.deepEqual(JSON.parse(options.body),{p_input:input});
   if(action==='agenda')return Response.json({organizationId,groupId,action,day:input.day,revision:2,entries:[],workload});
   if(action==='analytics')return Response.json({organizationId,groupId,action,revision:2,workload,cases:[{private:true}],
    report:{scope:'personal',start:input.start,end:input.end,summary:{active:3},internal:'excluded'}});
   return Response.json({organizationId,groupId,action,role,revision:3,page:0,cases:[],workload});
  });
 }
 for(const action of ['routing','balance','cover','end_cover','appointment_rule']){
  assert.equal((await send(action,false)).status,400);
  const response=await send(action,true);
  assert.equal(response.status,200);
  assert.equal((await response.json()).workload,undefined);
 }
 assert.equal(calls,5);
 assert.deepEqual(await (await send('agenda',false)).json(),{organizationId,groupId,action:'agenda',day:'2027-01-01',revision:2,entries:[]});
 const analytics=await send('analytics',false,'Processor');
 assert.equal(analytics.status,200);
 assert.equal(analytics.headers.get('cache-control'),'no-store');
 assert.deepEqual(await analytics.json(),{organizationId,groupId,action:'analytics',revision:2,
  report:{scope:'personal',start:'2026-12-01',end:'2026-12-10',summary:{active:3}}});
 for(const role of ['Owner','Manager','Approver','Processor','Viewer']){
  const queue=await (await send('queue',false,role)).json();
  assert.equal(queue.action,'queue');
  assert.deepEqual(queue.workload,['Owner','Manager'].includes(role)?workload:undefined);
 }
});

test('appointment mutations require a verified session, fresh receipt and confirmation',async()=>{
 const origin='https://talaworks.ceintelly.com',organizationId=id(),groupId=id(),submissionId=id();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 for(const k of ['API','PUBLIC_API','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING'])env['TALAWORKS_WORKER_'+k+'_REVIEWED']='true';
 const body={organizationId,groupId,submissionId,action:'appointment',expectedRevision:2,requestId:id(),
  confirm:true,booking:{action:'book',time:'2027-01-05 10:00',seq:0},timeline:'applicant'};
 let calls=0;
 async function send(input){
  const request=new Request('https://talaworks-api.ceintelly.com/api/v1/case-activity',{method:'POST',
   headers:{origin,'cf-connecting-ip':'192.0.2.4','content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',
    authorization:'Bearer '+id()},body:JSON.stringify(input)});
  return intakePolicy(request,env,async(url,options)=>{
   calls++;
   assert.equal(url,env.SUPABASE_URL+'/rest/v1/rpc/tw_case_activity_v1');
   assert.deepEqual(JSON.parse(options.body),{p_input:body});
   const author={kind:'staff',name:'Ana Cruz',details:{position:'Officer',secret:true},principalId:id()};
   return Response.json({organizationId,groupId,submissionId,revision:2,visits:[],messages:[{kind:'staff',author},{kind:'applicant',author}],internal:'private',
    appointment:{state:'scheduled',time:input.booking.time},
    timeline:{earlier:false,later:false,items:['read','none','read'].map((access,i)=>({
     access,state:i===2?'draft':'received',assignment:{kind:'assigned',name:'Ana Cruz',details:{position:'Officer',staff:id(),private:'secret'},internal:'secret'},events:[{state:'in_review',author}]
    }))}});
  });
 }
 for(const invalid of [{confirm:false},{expectedRevision:null},{requestId:'invalid'}])assert.equal((await send({...body,...invalid})).status,400);
 const res=await send(body);
 assert.equal(calls,1);
 assert.equal(res.headers.get('cache-control'),'no-store');
 const data=await res.json();
 assert.equal(data.internal,undefined);
 assert.equal(data.appointment.state,'scheduled');
 assert.equal(data.timeline.items[0].assignment,undefined);
 const timeline=(await (await send({...body,includeAssignees:true})).json()).timeline;
 assert.deepEqual(timeline.items[0].assignment,{kind:'assigned',name:'Ana Cruz'});
 assert.deepEqual(timeline.items[1],{access:'none'});
 assert.equal(timeline.items[2].assignment,undefined);
 const rich=(await (await send({...body,includeAssignees:true,includeStaffProfiles:true})).json()).timeline;
 assert.deepEqual(rich.items[0].assignment,{kind:'assigned',name:'Ana Cruz',details:{position:'Officer'}});
 assert.deepEqual(rich.items[1],{access:'none'});
 assert.equal(rich.items[2].assignment,undefined);
 assert.equal(rich.items[0].events[0].author,undefined);
 assert.equal(data.messages[0].author,undefined);
 const named=await (await send({...body,includeAuthors:true})).json();
 assert.deepEqual(named.messages[0].author,{kind:'staff',name:'Ana Cruz',details:{position:'Officer'}});
 assert.equal(named.messages[1].author,undefined);
 assert.deepEqual(named.timeline.items[0].events[0].author,named.messages[0].author);
 assert.deepEqual(named.timeline.items[1],{access:'none'});
});

test('staff profile endpoint requires authentication and checks the returned member and organization',async()=>{
 const origin='https://talaworks.ceintelly.com',organizationId=id(),staff=id();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 for(const k of ['API','PUBLIC_API','GROUP_DIRECTORY','DATA_INTAKE'])env['TALAWORKS_WORKER_'+k+'_REVIEWED']='true';
 const input={action:'read',organizationId,staff};
 const send=(change={},authorized=true)=>staffProfileRequest(new Request('https://talaworks-api.ceintelly.com/api/v1/organization-staff',{
  method:'POST',headers:{origin,'cf-connecting-ip':'192.0.2.4','content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',
   ...(authorized?{authorization:'Bearer '+id()}:{})},body:JSON.stringify(input)}),env,async(url,options)=>{
   assert.equal(url,env.SUPABASE_URL+'/rest/v1/rpc/tw_organization_staff_v1');
   assert.deepEqual(JSON.parse(options.body),{p_input:input});
   return Response.json({organizationId,staff,canEdit:true,details:null,revision:0,...change});
  });
 assert.equal((await send({},false)).status,401);
 assert.equal((await send({staff:id()})).status,503);
 assert.equal((await send({organizationId:id()})).status,503);
 assert.equal((await send({details:{personal:{}}})).status,503);
 assert.equal((await send()).status,200);
});

test('same Viewer session rechecks task access on denial and recovery',async()=>{
 const origin='https://talaworks.ceintelly.com',authorization='Bearer '+id();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 for(const k of ['API','PUBLIC_API','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING'])env['TALAWORKS_WORKER_'+k+'_REVIEWED']='true';
 const self=id(),submissionId=id(),scope={organizationId:id(),groupId:id()};
 const input={...scope,action:'queue',expectedActor:self,submissionId};
 const allowed={...scope,action:'queue',self,revision:1,page:0,role:'Viewer',
  cases:[{id:submissionId,state:'received',mine:false,readOnly:true}],
  history:['internal'],candidates:['internal'],fields:['internal'],loads:['internal']};
 async function request(row,status=200,command=input){
  const req=new Request('https://talaworks-api.ceintelly.com/api/v1/group-dashboard',{method:'POST',
   headers:{origin,authorization,'cf-connecting-ip':'192.0.2.4','content-type':'application/json',
     'x-talaworks-contract':'2026-11-30.v1'},body:JSON.stringify(command)});
  const calls=[];
  const response=await intakePolicy(req,env,async(url,options)=>{
   calls.push([url,options.headers.authorization,JSON.parse(options.body)]);
   return Response.json(row,{status});
  });
  assert.deepEqual(calls,[[env.SUPABASE_URL+'/rest/v1/rpc/tw_group_dashboard_v1',authorization,{p_input:command}]]);
  assert.equal(response.headers.get('cache-control'),'no-store');
  const body=await response.json();
  assert.doesNotMatch(JSON.stringify(body),/internal/);
  if(!response.ok) assert.ok(!JSON.stringify(body).includes(submissionId));
  return {status:response.status,body};
 }
 const first=await request(allowed);
 assert.equal(first.status,200);
 assert.deepEqual(first.body.cases,allowed.cases);
 assert.deepEqual(first.body.history,[]);
 assert.deepEqual(first.body.candidates,[]);
 const refused={code:'42501',message:'internal'};
 for(const status of [403,400]){
  assert.equal((await request(refused,status)).status,403);
  assert.deepEqual(await request(allowed),first);
 }
 assert.equal((await request(refused,403,{...input,action:'assign',groupRevision:1,confirm:true})).status,403);
 assert.equal((await request({...allowed,self:id()})).status,503);
 assert.equal((await request({...allowed,cases:[{...allowed.cases[0],readOnly:false}]})).status,503);
});
