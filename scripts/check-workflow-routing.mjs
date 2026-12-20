// Disposable PostgreSQL rehearsal for the workflow candidate migrations.
// Reuse the repository's migration order and synthetic, rollback-only tests.
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import assert from 'node:assert/strict';
const {PGlite}=createRequire(import.meta.url)(process.env.TALAWORKS_TEST_PGLITE||'@electric-sql/pglite');
const read=path=>readFileSync(new URL('../'+path,import.meta.url),'utf8');
const sequence=read('scripts/test-disposable-postgres.sh').match(/sql_sequence=\(([^)]*)\)/)[1].trim().split(/\s+/);
const end=sequence.indexOf('tests/sql/workflow-attachment-reservation-regression.sql');
assert.ok(end>0);
const db=new PGlite();
let passed=0;
try{
 const modern=Number((await db.query('show server_version_num')).rows[0].server_version_num)>=180000;
 for(const file of sequence.slice(0,end+1)){
  if(!/^(docs\/sql\/|tests\/sql\/(auth-fixture|workflow-))/.test(file))continue;
  let sql=read(file).replace(/^\\set ON_ERROR_STOP on\s*/m,'');
  // PG18+ includes NOT NULL rows in pg_constraint. Keep the PG16 count
  // semantics for the D2 prerequisites, without changing D3 SQL.
  if(modern&&file.startsWith('docs/sql/d2-'))sql=sql.replace(
   /count\(\*\) from pg_constraint where conrelid='tw_identity\.[a-z_]+'::regclass and convalidated\)/g,
   match=>match.slice(0,-1)+" and contype <> 'n')");
  try{await db.exec(sql);}
  catch(error){throw new Error([file,error.message,error.detail,error.where,error.position].filter(Boolean).join('\n'));}
  if(file.startsWith('tests/sql/workflow-')){passed++;console.log('PASS',file);}
 }
 assert.ok(passed>=15);
 console.log(passed,'workflow SQL regressions passed');
}finally{await db.close();}
