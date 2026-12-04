import test from 'node:test';
import assert from 'node:assert/strict';
import {workerDatabaseConfig} from '../src/workers/database-bindings.ts';
import {createWorkerRequestPool} from '../src/workers/request-pool.ts';
import {transferTransaction} from '../src/storage/transfer-transaction.ts';
const env={SUPABASE_URL:'https://abcdefghijklmnopqrst.supabase.co',TALAWORKS_WORKER_DB_PROBE_REVIEWED:'true',TALAWORKS_ATTACHMENT_DB_PASSWORD:'synthetic-password-not-real',TALAWORKS_ATTACHMENT_DB_CA:'-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----'};
const config=workerDatabaseConfig(env,'api')!;
test('secret bindings are opt-in and role-specific; no filesystem or alternate origin',()=>{
 assert.equal(workerDatabaseConfig({},'api'),null);
 assert.equal(config.host,'db.abcdefghijklmnopqrst.supabase.co');
 assert.equal(config.user,'tw_attachment_api_login');
 const cleanup={SUPABASE_URL:env.SUPABASE_URL,TALAWORKS_WORKER_DB_PROBE_REVIEWED:'true',TALAWORKS_CLEANUP_DB_PASSWORD:env.TALAWORKS_ATTACHMENT_DB_PASSWORD,TALAWORKS_CLEANUP_DB_CA:env.TALAWORKS_ATTACHMENT_DB_CA};
 assert.equal(workerDatabaseConfig(cleanup,'cleanup')?.user,'tw_attachment_cleanup_login');
 for(const patch of [{TALAWORKS_CLEANUP_DB_PASSWORD:'foreign'},{TALAWORKS_ATTACHMENT_TRANSFER_ENABLED:'true'},{NODE_TLS_REJECT_UNAUTHORIZED:'0'},{SUPABASE_URL:'https://foreign.invalid'},{TALAWORKS_ATTACHMENT_DB_PASSWORD:'short'},{TALAWORKS_ATTACHMENT_DB_CA:'not a cert'},{TALAWORKS_WORKER_DB_PROBE_REVIEWED:true}])assert.throws(()=>workerDatabaseConfig({...env,...patch},'api'));
 assert.throws(()=>workerDatabaseConfig(env,'cleanup'));
});
function fixture(fault?:string){
 const events:string[]=[],clients:object[]=[];
 const pool=createWorkerRequestPool(config,options=>{
  assert.equal(options.host,config.host);assert.equal(options.user,config.user);assert.deepEqual(options.ssl,{ca:config.ca,rejectUnauthorized:true,servername:config.host});
  const client={connection:{stream:{authorized:fault!=='unauthorized',encrypted:fault!=='plaintext'}},on(){},async connect(){events.push('connect');if(fault==='connect')throw Error('synthetic');},async query(sql:string,params?:unknown[]){
   events.push(sql);
   if(sql.startsWith('SELECT session_user'))return {rows:[{login:fault==='login'?'postgres':config.user,role:config.user,db:'postgres',tls:fault!=='sql-tls'}]};
   if(sql==='SELECT business'){assert.deepEqual(params,['value']);if(fault==='query')throw Error('synthetic');}
   return {rows:[]};
  },async end(){events.push('end');if(fault==='close')throw Error('synthetic');}};
  clients.push(client);return client;
 });
 return {pool,events,clients};
}
test('each checkout uses a new verified socket and closes before next checkout; transaction semantics preserved',async()=>{
 const f=fixture();
 const actor=async()=>({principalId:'10000000-0000-4000-8000-000000000001',sessionId:'10000000-0000-4000-8000-000000000002'});
 for(let i=0;i<2;i++)await transferTransaction(f.pool,actor,true,c=>c.query('SELECT business',['value']));
 await f.pool.end();assert.equal(f.clients.length,2);assert.notEqual(f.clients[0],f.clients[1]);
 assert.equal(f.events.filter(e=>e==='end').length,2);
 assert.equal(f.events.filter(e=>e==='SET LOCAL ROLE tw_attachment_service').length,2);
 await assert.rejects(f.pool.connect());
});
test('wrong TLS or identity fails before transaction; every failed connection is closed',async()=>{
 for(const fault of ['unauthorized','plaintext','login','sql-tls','connect']){
  const f=fixture(fault);await assert.rejects(f.pool.connect(),/WORKER_DATABASE_UNCONFIRMED/);await f.pool.end();assert.equal(f.events.includes('BEGIN'),false);assert.equal(f.events.filter(e=>e==='end').length,1);
 }
});
test('concurrent checkout, post-release query and close failure fail closed',async()=>{
 const f=fixture();const c=await f.pool.connect();await assert.rejects(f.pool.connect());c.release();await assert.rejects(c.query('SELECT business'));await f.pool.end();
 const g=fixture('close');const d=await g.pool.connect();d.release();await assert.rejects(g.pool.end());await assert.rejects(g.pool.connect());
 const q=fixture('query');await assert.rejects(transferTransaction(q.pool,async()=>({principalId:'10000000-0000-4000-8000-000000000001',sessionId:'10000000-0000-4000-8000-000000000002'}),true,c=>c.query('SELECT business',['value'])));await q.pool.end();assert.ok(q.events.includes('ROLLBACK'));assert.equal(q.events.filter(e=>e==='end').length,1);
});
