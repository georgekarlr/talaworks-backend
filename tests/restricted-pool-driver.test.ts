import test from 'node:test';
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {createRestrictedPool,type RestrictedPoolConfig} from '../src/storage/restricted-pool.ts';

const config:RestrictedPoolConfig={host:'db.abcdefghijklmnopqrst.supabase.co',port:5432,database:'postgres',user:'tw_attachment_api_login',password:'fixture-password-never-used',ca:'fixture-ca-never-used'};
test('locked pg driver loads and both restricted pools can be constructed and closed without connecting',async()=>{
 const require=createRequire(import.meta.url);
 assert.equal(require('pg/package.json').version,'8.23.1');
 for(const user of ['tw_attachment_api_login','tw_attachment_cleanup_login'] as const){
  const pool=createRestrictedPool({...config,user});
  await pool.end();
 }
});
test('rejects non-designated database users before opening a connection',()=>{
 assert.throws(()=>createRestrictedPool({...config,user:'postgres'} as unknown as RestrictedPoolConfig),/RESTRICTED_POOL_UNAVAILABLE/);
});
