// Offline rehearsal only. No network, filesystem archive, provider or hosted project.
import {PGlite} from '@electric-sql/pglite';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {setupQueue} from './fixtures/queue-access.mjs';

test('restore a queue snapshot with its grants, revocation, assignment and history',async t=>{
 const source=new PGlite();
 let restored;
 t.after(async()=>{await restored?.close();await source.close()});
 const {o,g,p1,p2,s,actor,run}=await setupQueue(source);
 await actor(p1);
 await run({action:'assign',expectedActor:p1,groupRevision:1,caseRevision:1,
  confirm:true,submissionId:s,handler:p1,sequence:0});
 await source.query("update tw_identity.memberships set status='revoked' where org_id=$1 and principal_id=$2",[o,p2]);
 const snapshot=async db=>(await db.query(`
  select
   (select jsonb_agg(to_jsonb(d) order by d.id) from tw_identity.data_submissions d) as submissions,
   (select jsonb_agg(to_jsonb(m) order by m.principal_id) from tw_identity.memberships m) as members,
   (select jsonb_agg(to_jsonb(g) order by g.principal_id) from tw_identity.group_grants g) as grants,
   (select jsonb_agg(to_jsonb(a)) from tw_identity.group_assignments_v1 a) as assignments,
   (select jsonb_agg(to_jsonb(h)) from tw_identity.task_history_v1 h) as history`)).rows[0];
 const baseline=await snapshot(source);
 assert.equal(baseline.submissions.length,25);
 assert.equal(baseline.history.length,1);
 const archive=await source.dumpDataDir();
 // A change after checkpoint distinguishes the original from the restored copy.
 await source.query("update tw_identity.memberships set status='revoked' where org_id=$1 and principal_id=$2",[o,p1]);
 await assert.rejects(run({expectedActor:p1}),{code:'42501'});
 restored=new PGlite({loadDataDir:archive});
 assert.deepEqual(await snapshot(restored),baseline);
 const task=async(actorId,expectedActor=actorId)=>{
  await restored.query("select set_config('test.actor',$1,false)",[actorId]);
  const input={action:'queue',organizationId:o,groupId:g,submissionId:s,expectedActor};
  return (await restored.query('select tw_identity.group_dashboard_v1($1) as result',[input])).rows[0].result;
 };
 const restoredTask=await task(p1);
 assert.equal(restoredTask.self,p1);
 assert.equal(restoredTask.cases[0].handler,p1);
 assert.equal(restoredTask.history.length,1);
 await assert.rejects(task(p2),{code:'42501'});
 await assert.rejects(task(p1,p2),{code:'42501'});
 assert.deepEqual(await snapshot(restored),baseline);
 // A backup cannot carry subsequent revocations. Reconcile access before serving.
 await restored.query("update tw_identity.memberships set status='revoked' where org_id=$1 and principal_id=$2",[o,p1]);
 await assert.rejects(task(p1),{code:'42501'});
 assert.deepEqual(await snapshot(restored),await snapshot(source));
});
