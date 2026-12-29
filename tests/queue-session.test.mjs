import {rehearsalDb} from './fixtures/rehearsal-db.mjs';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {setupQueue} from './fixtures/queue-access.mjs';

test('a live grant cannot outlast its account, organization membership, paid seat or term',async()=>{
 const db=await rehearsalDb();
 try{
  const {o,g,p1,p2,owner,s,actor,run}=await setupQueue(db);
  const denied=promise=>assert.rejects(promise,{code:'42501'});
  const list=()=>run({expectedActor:p1});
  const task=()=>run({submissionId:s,expectedActor:p1});
  const assign=(handler=p1)=>run({action:'assign',expectedActor:p1,groupRevision:1,caseRevision:1,
    confirm:true,submissionId:s,handler,sequence:0});
  await actor(p1);
  assert.equal((await run()).self,undefined);
  assert.equal((await list()).self,p1);
  assert.equal((await task()).candidates[0].id,p1);
  await denied(run({expectedActor:null}));
  await denied(run({expectedActor:p1,organizationId:randomUUID()}));
  await denied(run({expectedActor:p1,groupId:randomUUID()}));
  await actor(owner);
  await denied(list());await denied(task());await denied(assign());
  await actor(p1);
  async function blocked(){
   await denied(list());await denied(task());await denied(assign());
  }
  await db.exec(`update tw_identity.memberships set status='revoked' where principal_id='${p1}'`);
  await blocked();
  await db.exec(`update tw_identity.memberships set status='active';
   insert into tw_billing_private.seat_preferences_v1(org_id,priority,revision) values('${o}',array['${p2}']::uuid[],1);
   update tw_billing_private.organization_invoices set billable_members=2`);
  await blocked();
  await actor(owner);
  assert.ok(!(await run({submissionId:s})).candidates.some(x=>x.id===p1));
  await denied(run({action:'assign',expectedActor:owner,groupRevision:1,caseRevision:1,
   confirm:true,submissionId:s,handler:p1,sequence:0}));
  await actor(p1);
  await db.exec("update tw_billing_private.organization_invoices set billable_members=6,period_end=now()-interval '1 minute'");
  await denied(list());await denied(task());await denied(assign());
  await db.exec("update tw_billing_private.organization_invoices set period_end=now()+interval '1 day'");
  assert.equal((await task()).history.length,0);
  await assign();
  assert.equal((await task()).history.length,1);
  await db.exec(`delete from tw_identity.group_grants where org_id='${o}' and group_id='${g}' and principal_id='${p1}'`);
  await blocked();
 }finally{await db.close()}
});

test('viewer and restricted processor cannot assign, reopen hidden cases or reuse a revoked grant',async t=>{
 const db=await rehearsalDb();
 t.after(()=>db.close());
 const {o,g,owner,p1,viewer,s,stage,actor,run}=await setupQueue(db);
 const denied=promise=>assert.rejects(promise,{code:'42501'});
 const task=who=>run({expectedActor:who,submissionId:s});
 const assign=(who,handler)=>run({action:'assign',expectedActor:who,groupRevision:1,caseRevision:1,
  confirm:true,submissionId:s,handler,sequence:0});
 await actor(viewer);
 const view=await task(viewer);
 assert.equal(view.role,'Viewer');
 assert.equal(view.cases[0].readOnly,true);
 assert.deepEqual(view.candidates,[]);
 await denied(assign(viewer,viewer));
 await denied(assign(viewer,p1));
 await denied(assign(owner,p1));
 await actor(owner);
 assert.ok(!(await task(owner)).candidates.some(x=>x.id===viewer));
 await denied(assign(owner,viewer));
 await actor(p1);
 assert.equal((await task(p1)).cases[0].readOnly,false);
 await db.query("insert into tw_identity.stage_limits_v1 values($1,$2,$3,$4,'read')",[o,g,p1,stage]);
 assert.equal((await task(p1)).cases[0].readOnly,true);
 await denied(assign(p1,p1));
 await db.query("update tw_identity.stage_limits_v1 set permission='none' where principal_id=$1",[p1]);
 assert.equal((await run({expectedActor:p1})).matched,0);
 await denied(task(p1));
 await denied(assign(p1,p1));
 await actor(viewer);
 await db.query('delete from tw_identity.group_grants where org_id=$1 and group_id=$2 and principal_id=$3',[o,g,viewer]);
 await denied(run({expectedActor:viewer}));
 await denied(task(viewer));
 await denied(assign(viewer,p1));
 assert.deepEqual((await db.query('select * from tw_identity.group_assignments_v1')).rows,[]);
 assert.deepEqual((await db.query('select * from tw_identity.task_history_v1')).rows,[]);
});
