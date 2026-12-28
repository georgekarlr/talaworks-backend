import {PGlite} from '@electric-sql/pglite';
import {setupQueue} from './fixtures/queue-access.mjs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';


test('queue filters, role and stage boundaries, claims, handoffs, expired claims and history',async()=>{
 const db=new PGlite();
 try{
 const {o,g,owner,mgr,p1,p2,viewer,citizen,s,stage,item,actor,run}=await setupQueue(db);
 const task=()=>run({submissionId:s});
 const assign=(handler,sequence,reason,caseRevision=1)=>run({action:'assign',caseRevision,confirm:true,submissionId:s,handler,sequence,reason});
 const deny=p=>assert.rejects(p,e=>['42501','40001','22023'].includes(e.code));
 await actor(id());await deny(run());
 await actor(owner);assert.equal((await run({search:'Company'})).matched,0);
 const config={action:'queue_title',groupRevision:1,confirm:true,version:1,field:item};
 await actor(mgr);await deny(run(config));await actor(owner);await run(config);
 assert.equal((await run()).cases.length,20);assert.equal((await run({page:1})).cases.length,5);
 assert.equal((await run({search:'company 1',stage:2})).matched,11);
 assert.equal((await run({order:'oldest'})).cases[0].id,s);
 assert.equal((await task()).cases[0].stage,2);
 await actor(viewer);assert.equal((await task()).candidates.length,0);await deny(assign(viewer,0));
 await actor(citizen);await deny(assign(citizen,0));
 await actor(p1);await deny(assign(p2,0));await deny(assign(p1,0,null,5));
 await assign(p1,0);assert.equal((await run({bucket:'mine'})).matched,1);
 await actor(p2);await deny(assign(p2,0));await deny(assign(p2,1,'Too early'));
 await actor(p1);await deny(assign(p2,1));await assign(p2,1,'Specialist review');
 await actor(mgr);assert.equal((await task()).history[0].reason,'Specialist review');
 assert.equal((await run()).loads[0].count,1);await assign(p1,2,'Staff absence');
 await db.exec("update tw_identity.group_assignments_v1 set assigned_at=now()-interval '6 minutes'");
 await actor(p2);assert.equal((await run({bucket:'takeover'})).matched,1);
 await db.exec(`insert into tw_identity.case_messages_v1 values('${s}','${p1}',clock_timestamp())`);
 await deny(assign(p2,3,'Resumed'));await db.exec("delete from tw_identity.case_messages_v1");
 await assign(p2,3,'Cover');await actor(mgr);await deny(assign(p1,3,'Stale'));
 await db.exec(`insert into tw_identity.stage_limits_v1 values('${o}','${g}','${p1}','${stage}','read')`);
 assert.ok(!(await task()).candidates.some(x=>x.id===p1));await deny(assign(p1,4,'Denied'));
 await actor(p1);assert.equal((await task()).history.length,0);
 await db.exec("update tw_identity.stage_limits_v1 set permission='none'");
 assert.equal((await run({search:'company'})).counts.all,0);await deny(task());
 await actor(owner);await db.exec(`update tw_identity.data_submissions set interactive_state=interactive_state||'{"request":"update"}' where id='${s}'`);
 assert.equal((await run({bucket:'waiting'})).matched,1);
 }finally{await db.close()}
});

test('worker validates queue scope, confirmation and response fields',async()=>{
 const {intakePolicy}=await import('../src/workers/intake-policy.ts');
 const origin='https://app.example.test',organizationId=id(),groupId=id(),submissionId=id();
 const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://test.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',
  TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',
  TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true',
  TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 const self=id(),row={id:submissionId,readOnly:false,mine:false,state:'received'};
 const req=(input={},rows=[row],extra={})=>intakePolicy(new Request('https://talaworks-api.ceintelly.com/api/v1/group-dashboard',
  {method:'POST',body:JSON.stringify({action:'queue',organizationId,groupId,submissionId,...input}),
   headers:{origin,authorization:'Bearer '+id(),'x-talaworks-contract':'2026-11-30.v1','cf-connecting-ip':'192.0.2.1','content-type':'application/json'}}),
   env,async()=>Response.json({action:input.action||'queue',organizationId,groupId,page:0,revision:3,cases:rows,role:'Processor',self,privateMarker:'hidden',...extra}));
 assert.equal((await req({},[{id:id()}])).status,503);
 assert.equal((await req({action:'queue_title',groupRevision:2})).status,400);
 const sensitive={history:[{reason:'internal'}],candidates:[{id:id()}],loads:[{count:4}],workload:{enabled:true},fields:[{label:'private'}]};
 assert.equal((await req({expectedActor:'invalid'})).status,400);
 assert.equal((await req({expectedActor:id()})).status,503);
 assert.equal((await req({submissionId:null})).status,400);
 assert.equal((await req({},[row],{role:'Viewer'})).status,503);
 for(const restricted of [{readOnly:true,mine:true},{readOnly:true,mine:false}]){
  const denied=await req({expectedActor:self},[{...row,...restricted}],sensitive);
  assert.equal(denied.status,200);
  const body=await denied.json();
  assert.deepEqual(body.history,[]);assert.deepEqual(body.candidates,[]);
  assert.deepEqual(body.loads,[]);assert.equal(body.workload,undefined);assert.equal(body.fields,undefined);
 }
 const list=await req({submissionId:undefined,expectedActor:self},[row],sensitive);
 const page=await list.json();
 assert.equal(page.self,self);assert.equal(page.history,undefined);assert.equal(page.candidates,undefined);
 const response=await req({expectedActor:self},[row],sensitive);
 assert.deepEqual((await response.clone().json()).history,sensitive.history);
 assert.equal(response.status,200);assert.equal((await response.json()).privateMarker,undefined);
});
