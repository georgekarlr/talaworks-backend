import test from 'node:test';
import {strict as assert} from 'node:assert';
import {randomUUID as id} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';

test('practice records require both a trusted gateway and the active account, with atomic changes and terminal revocation',async t=>{
  const db=new PGlite();
  t.after(()=>db.close());
  await db.exec(`CREATE ROLE authenticated; CREATE ROLE anon; CREATE ROLE service_role;
    CREATE SCHEMA tw_identity;
    CREATE FUNCTION tw_identity.actor() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('fixture.actor')::uuid $$;
    REVOKE ALL ON SCHEMA tw_identity FROM PUBLIC;`);
  await db.exec(readFileSync(new URL('../src/bridge/demo.sql',import.meta.url),'utf8'));
  await db.exec(`INSERT INTO talabridge_demo.gateway(digest) VALUES (sha256(convert_to(repeat('a',64),'UTF8')));`);
  const actor=id(),other=id(),app=id(),data={name:'Practice',revoked:false,permissions:['read']};
  async function call(input:object,account=actor,proof='a'.repeat(64)){
    return db.transaction(async tx=>{
      await tx.exec('SET LOCAL ROLE authenticated');
      await tx.query("SELECT set_config('fixture.actor',$1,true),set_config('request.headers',$2,true)",
        [account,JSON.stringify({'x-talabridge-demo':proof})]);
      return (await tx.query<{v:unknown}>('SELECT public.tw_talabridge_demo_v1($1) AS v',
        [JSON.stringify({actor:account,id:app,...input})])).rows[0].v;
    });
  }
  await assert.rejects(db.exec('SET ROLE authenticated; SELECT * FROM talabridge_demo.apps'));
  await db.exec('RESET ROLE');
  await assert.rejects(db.exec("SET ROLE anon; SELECT public.tw_talabridge_demo_v1('{}')"));
  await db.exec('RESET ROLE');
  await assert.rejects(call({action:'list'},actor,'b'.repeat(64)));
  await assert.rejects(call({action:'register',data,actor:other}));
  assert.equal(await call({action:'register',data}),true);
  assert.equal(await call({action:'register',id:id(),data}),false);
  assert.deepEqual(await call({action:'read'}),{version:1,data});
  assert.equal(await call({action:'read'},other),null);
  assert.deepEqual(await call({action:'list'},other),[]);
  assert.equal(await call({action:'save',version:1,data},other),false);
  assert.equal(await call({action:'remove',version:1}),false);
  assert.equal(await call({action:'save',version:1,data:{...data,revoked:true}}),true);
  assert.equal(await call({action:'save',version:1,data}),false);
  assert.equal(await call({action:'save',version:2,data}),false);
  assert.equal(await call({action:'remove',version:2}),true);
  assert.deepEqual(await call({action:'list'}),[]);
});
