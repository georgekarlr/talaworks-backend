import {PGlite} from '@electric-sql/pglite';
import {pgcrypto} from '@electric-sql/pglite/contrib/pgcrypto';
import {createHmac,randomBytes,randomUUID} from 'node:crypto';
import {baseline,migration,snapshot} from './fixtures/retention-setup.mjs';
import assert from 'node:assert/strict';
import test from 'node:test';
import {retentionScheduler} from './fixtures/retention-scheduler.mjs';

test('retention claims, verified releases and pooled capacity', async t => {
  const db = new PGlite({extensions:{pgcrypto}});
  t.after(()=>db.close());
  const key = randomBytes(32);
  const exec = sql=>db.exec(sql);
  const value = async sql=>(await db.query(sql)).rows[0].v;
  async function signed(action, fields={}) {
    const body=JSON.stringify({action,nonce:randomUUID(),expires:Math.floor(Date.now()/1000)+45,...fields});
    const mac=createHmac('sha256',key).update('rejected-retention-v1\n'+body).digest('hex');
    return (await db.query('select public.tw_rejected_cleanup_v1($1,$2) v',[body,mac])).rows[0].v;
  }
  const idle=async()=>assert.deepEqual(await signed('claim'),{status:'idle'});
  const health=async()=>(await db.query(snapshot)).rows[0];
  const capacity=()=>value('select quota_bytes::int v from attachment_destinations');
  const age="update document_edits_v1 set last_claimed_at=now()-interval '16 minutes'";
  await exec(baseline(key));
  const releaseOutput='update approval_output_reservations set released_at=now()';
  await t.test('pre-upgrade reproduces a blocked queue and a blocked pool return', async()=>{
    await assert.rejects(signed('claim'),/Removal target not confirmed/);
    await assert.rejects(exec(releaseOutput),/Storage allocated/);
  });
  await exec('begin;'+migration+'commit;');
  await t.test('only supported and confirmed targets become eligible',async()=>{
    const before=await health();
    assert.equal(+before.due_held,1);
    assert.equal(+before.charged_bytes,150);
    assert.equal(+before.owner_bytes,200);
    assert.equal(+before.capacity_alerts,1);
    assert.equal(+before.pool_mismatches,0);
    await idle();
    await exec("delete from multipart_upload_sessions; update storage_attempts_v2 set transfer_kind='multipart'");
    await idle();
    await exec("update storage_attempts_v2 set transfer_kind='single'; update managed_destination_bindings set provider='posix_volume_v1'");
    await idle();
    await exec("update managed_destination_bindings set provider='b2_native_v4'; update storage_dispatch_v2 set result_digest=null");
    await idle();
    await exec("update storage_dispatch_v2 set result_digest='ok'; update rejected_retention_v1 set enabled_at=now()");
    await idle();
    await exec(`update rejected_retention_v1 set enabled_at=now()-interval '2 days';
      insert into data_submissions select gen_random_uuid(),org_id,group_id,applicant_id,'draft',now(),1 from data_submissions;
      insert into file_links_v1 select s.id,r.id,null from data_submissions s cross join attachment_reservations r where s.status='draft'`);
    await idle();
    await exec("update file_links_v1 set detached_at=now()");
    await idle();
    await exec(`update file_links_v1 set detached_at=now()-interval '2 days';
     create trigger attempt_guard before update on storage_attempts_v2 for each row execute function storage_guard_attempt_v2()`);
  });
  assert.equal(+(await health()).due_ready,1);
  await t.test('unsigned, expired and replayed scheduler commands cannot start cleanup',async()=>{
    await assert.rejects(db.query('select public.tw_rejected_cleanup_v1($1,$2)',['{}','0'.repeat(64)]),/Access denied/);
    await assert.rejects(signed('claim',{expires:0}),/Access denied/);
    const nonce=randomUUID();
    await exec('begin');
    try {
      assert.equal((await signed('claim',{nonce})).status,'pending');
      await assert.rejects(signed('claim',{nonce}),e=>e.code==='23505');
    } finally {await exec('rollback');}
    assert.equal(+(await health()).pending,0);
  });
  await t.test('scheduled retry after a lost provider response verifies absence and releases exactly once',async()=>{
    const name=await value("select 'org-'||org_id||'/'||destination_id||'/'||object_id v from attachment_reservations");
    const {calls,run}=retentionScheduler(db,key,name);
    await exec('begin');
    try {
      await run();
      const claim=calls.claims[0];
      assert.equal(claim.status,'pending');
      assert.deepEqual(calls.deletes,[{fileName:name,fileId:'version'}]);
      assert.equal(+(await health()).pending,1);
      assert.equal(await capacity(),150);
      await run();
      assert.equal(calls.claims[1].status,'idle');
      assert.equal(calls.finishes.length,0);
      await exec(age);
      await run();
      assert.deepEqual(calls.claims[2],claim);
      assert.equal(calls.claims[3].status,'idle');
      assert.deepEqual(calls.finishes,[claim.job]);
      assert.equal(calls.deletes.length,1);
      assert.deepEqual(calls.versions,[name,name,name]);
      assert.deepEqual(calls.unfinished,calls.versions);
      assert.equal(await capacity(),50);
      const h=await health();
      assert.equal(+h.pending,0);
      assert.equal(+h.release_mismatches,0);
      assert.equal(+h.pool_mismatches,0);
      assert.equal(+h.charged_bytes,50);
    } finally {await exec('rollback');}
  });
  const {job,digest,status}=await signed('claim');
  assert.equal(status,'pending');
  await t.test('a claim, timeout or mismatched observation cannot free bytes',async()=>{
    await idle();
    await exec('delete from rejected_retention_v1;'+age);
    await exec("update managed_destination_bindings set provider='posix_volume_v1'");
    await idle();
    assert.equal(+(await health()).retry_review,1);
    await assert.rejects(signed('finish',{job,digest}),/Ineligible file/);
    await exec("update managed_destination_bindings set provider='b2_native_v4'");
    assert.equal((await signed('claim')).job,job);
    await assert.rejects(signed('finish',{job,digest:'invalid'}),/Observation conflict/);
    await assert.rejects(exec("update attachment_reservations set released_at=now(),release_reason='verified_absent'"),/capacity retained/);
    assert.equal(await capacity(),150);
  });
  await t.test('exact pool returns work over quota while growth, scope changes and undercutting fail',async()=>{
    for (const change of ['quota_bytes=151','quota_bytes=49','group_id=gen_random_uuid(),quota_bytes=50']) {
      await assert.rejects(exec('update attachment_destinations set '+change),/Storage allocated/);
    }
    assert.deepEqual(await signed('finish',{job,digest}),{status:'released'});
    await assert.rejects(signed('finish',{job,digest}));
    assert.equal(await capacity(),50);
    assert.equal(await value("select count(*)::int v from audit where event='rejected_cleanup_completed'"),1);
    assert.equal(await value('select max_held_bytes::int v from storage_destination_budget_v2'),50);
    await exec('update organization_database_quota_v1 set additional_gb=null;'+releaseOutput);
    assert.equal(await capacity(),1);
    const after=await health();
    assert.equal(+after.pending,0);
    assert.equal(+after.release_mismatches,0);
    assert.equal(+after.charged_bytes,0);
    assert.equal(+after.unknown_capacity,1);
    assert.equal(+after.pool_mismatches,0);
    await exec("update document_edits_v1 set evidence=null;update storage_destination_budget_v2 set max_held_bytes=5");
    const drift=await health();
    assert.equal(+drift.release_mismatches,1);
    assert.equal(+drift.pool_mismatches,1);
    await assert.rejects(exec('update attachment_destinations set quota_bytes=2'),/Storage allocated/);
    await idle();
  });
});
