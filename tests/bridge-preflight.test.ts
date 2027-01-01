import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {PGlite} from '@electric-sql/pglite';
import {nativeFixture} from './bridge-native-fixture.mjs';

const source=(path:string)=>readFileSync(new URL('../'+path,import.meta.url),'utf8');
const preflight=source('scripts/check-talabridge-database.sql');

// Every check must be usable before granting the service any write privileges.
async function inspect(db:PGlite){
  await db.exec('BEGIN READ ONLY');
  try{
    const {rows}=await db.query<{profile:string;blockers:string[]}>(preflight);
    assert.equal(rows.length,1);
    return rows[0];
  }finally{await db.exec('ROLLBACK');}
}

test('accept only the native contract with durable, unique confirmations',async t=>{
  const f=await nativeFixture();
  const db=f.db;
  t.after(()=>db.close());
  assert.deepEqual(await inspect(db),{
    profile:'native',blockers:['Missing or incompatible table talabridge_native.confirmations']
  });
  await db.exec(source('src/bridge/native-receipts.sql'));
  assert.deepEqual(await inspect(db),{profile:'native',blockers:[]});
  await db.exec(`ALTER FUNCTION tw_identity.flow_command_v1(jsonb) RENAME TO unavailable;
    ALTER TABLE talabridge_native.confirmations DROP CONSTRAINT confirmations_pkey;
    GRANT SELECT (receipt) ON talabridge_native.confirmations TO authenticated;`);
  assert.deepEqual((await inspect(db)).blockers,[
    'Missing or incompatible function tw_identity.flow_command_v1(jsonb)',
    'Missing or incompatible unique key on talabridge_native.confirmations (operation)',
    'Public or web grant on a private relation'
  ]);
  await db.exec('CREATE SCHEMA talabridge');
  assert.deepEqual(await inspect(db),{profile:'mixed',blockers:[
    'Public or web grant on a private relation','Separate the native and registry databases'
  ]});
});

test('require separate registry, active identity and grant uniqueness, recovery and private audit',async t=>{
  const db=new PGlite();
  t.after(()=>db.close());
  assert.deepEqual(await inspect(db),{profile:'unconfigured',blockers:['No installation found']});
  await db.exec(source('src/bridge/schema.sql'));
  assert.deepEqual(await inspect(db),{profile:'registry',blockers:[]});
  await db.exec('DROP TABLE talabridge.identity_log');
  assert.deepEqual((await inspect(db)).blockers,['Missing or incompatible table talabridge.identity_log']);
  await db.exec(source('src/bridge/upgrade-identity.sql'));
  assert.deepEqual(await inspect(db),{profile:'registry',blockers:[]});
  await db.exec(`DROP TABLE talabridge.management_log;
    DROP INDEX talabridge.active_grant;
    DROP INDEX talabridge.active_identity;
    CREATE UNIQUE INDEX active_grant ON talabridge.grants(client,identity_id) WHERE revoked;
    CREATE UNIQUE INDEX active_identity ON talabridge.links(issuer,tenant) WHERE NOT revoked;
    ALTER TABLE talabridge.commands ALTER COLUMN operation DROP NOT NULL;
    GRANT USAGE ON SCHEMA talabridge TO PUBLIC;
    GRANT SELECT ON talabridge.proofs TO PUBLIC;`);
  assert.deepEqual((await inspect(db)).blockers,[
    'Missing or incompatible table talabridge.management_log',
    'Missing or incompatible unique key on talabridge.commands (operation)',
    'Missing or incompatible unique key on talabridge.grants (client,identity_id)',
    'Missing or incompatible unique key on talabridge.links (issuer,tenant,subject)',
    'Public or web access to the private schema',
    'Public or web grant on a private relation'
  ]);
});
