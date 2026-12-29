// Disposable loopback cluster only. Does not accept a database URL or invoke a storage provider.
import {Client} from 'pg';
import {baseline,migration,snapshot} from '../tests/fixtures/retention-setup.mjs';
import {randomBytes,randomInt,createHmac,randomUUID} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,writeFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import assert from 'node:assert/strict';
import {setTimeout as pause} from 'node:timers/promises';

const key=randomBytes(32);
async function call(client,action='claim',fields={}) {
  const body=JSON.stringify({action,...fields,nonce:randomUUID(),expires:Math.floor(Date.now()/1000)+45});
  const mac=createHmac('sha256',key).update('rejected-retention-v1\n'+body).digest('hex');
  return (await client.query('select public.tw_rejected_cleanup_v1($1,$2) as result',[body,mac])).rows[0].result;
}

// Require all sessions to have selected a candidate before releasing the budget lock.
async function race(control,workers) {
  await control.query('begin;select * from storage_attempt_budget_v2 where singleton for update');
  const jobs=Promise.allSettled(workers.map(c=>call(c)));
  try {
    const deadline=Date.now()+8000;
    const ids=workers.map(c=>c.processID);
    for (;;) {
      const {rows}=await control.query(
        'select pid from unnest($1::int[]) as t(pid) where cardinality(pg_blocking_pids(pid))>0',[ids]);
      if(rows.length===workers.length) break;
      assert.ok(Date.now()<deadline,'Did not observe all workers waiting for a lock');
      await pause(20);
    }
  } finally { await control.query('rollback'); }
  const responses=(await jobs).map(r=>{
    if(r.status==='rejected') throw r.reason;
    return r.value;
  });
  assert.equal(responses.filter(r=>r.status==='idle').length,workers.length-1);
  const [claim]=responses.filter(r=>r.status==='pending');
  assert.ok(claim?.job);
  return claim;
}

async function exercise([control,...workers]) {
  await control.query(baseline(key));
  await control.query('begin;'+migration+'commit;');
  await control.query(`delete from multipart_upload_sessions;
    create trigger attempt_guard before update on storage_attempts_v2
    for each row execute function storage_guard_attempt_v2()`);
  const first=await race(control,workers);
  assert.equal((await call(control)).status,'idle');
  await control.query("update document_edits_v1 set last_claimed_at=now()-interval '16 minutes'");
  const retry=await race(control,workers);
  assert.deepEqual(retry,first);
  const before=(await control.query(snapshot)).rows[0];
  assert.equal(+before.pending,1);
  assert.equal(+before.charged_bytes,150);
  const {job,digest}=retry;
  assert.deepEqual(await call(control,'finish',{job,digest}),{status:'released'});
  const after=(await control.query(snapshot)).rows[0];
  assert.equal(+after.pending,0);
  assert.equal(+after.charged_bytes,50);
  assert.equal(+after.assigned_bytes,50);
  assert.equal(+after.pool_mismatches,0);
  assert.equal(+after.release_mismatches,0);
  assert.equal((await control.query('select * from document_edits_v1')).rowCount,1);
  console.log('Eight workers, one initial claim, one matching retry, one verified accounting release.');
}

const bin=process.argv[2];
assert.ok(bin,'Pass a local PostgreSQL bin directory containing initdb and pg_ctl');
const root=mkdtempSync(join(tmpdir(),'tw-retention-'));
const data=join(root,'data'),passFile=join(root,'password');
const password=randomBytes(32).toString('hex'),port=randomInt(49152,65536);
const run=(name,args)=>execFileSync(resolve(bin,name),['-D',data,...args],{
  env:Object.fromEntries(Object.entries(process.env).filter(([name])=>!name.startsWith('PG'))),
  timeout:60000
});
let started=false;
const clients=[];
try {
  writeFileSync(passFile,password,{mode:0o600});
  run('initdb',['--auth-local=reject','--auth-host=scram-sha-256','--pwfile='+passFile,
    '--encoding=UTF8','--no-locale','-U','postgres','--no-sync']);
  run('pg_ctl',['-l',join(root,'postgres.log'),'-o',
    "-c listen_addresses=127.0.0.1 -c unix_socket_directories='' -p "+port,'-w','start']);
  started=true;
  for(let i=0;i<9;i++){
    const c=new Client({host:'127.0.0.1',port,user:'postgres',password,database:'postgres',
      ssl:false,connectionTimeoutMillis:5000,statement_timeout:15000});
    await c.connect();
    clients.push(c);
  }
  await exercise(clients);
} finally {
  await Promise.allSettled(clients.map(c=>c.end()));
  if(started) run('pg_ctl',['-m','fast','-w','stop']);
  rmSync(root,{recursive:true,force:true});
}
