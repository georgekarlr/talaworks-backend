import {randomBytes,randomInt} from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,rmSync,existsSync,readFileSync,writeFileSync,unlinkSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {isAbsolute,join} from 'node:path';
import assert from 'node:assert/strict';

// This switch selects local executables, never an existing database or a URL.
export async function rehearsalDb(options){
 const bin=process.env.TALAWORKS_TEST_PG_BIN;
 if(!bin)return new PGlite(options);
 assert.ok(isAbsolute(bin),'Supply an absolute PostgreSQL bin directory');
 const {Client}=await import('pg');
 const dir=mkdtempSync(join(tmpdir(),'twpg-'));
 const data=join(dir,'data');
 const run=(cmd,...args)=>execFileSync(join(bin,cmd),args,{
  env:{PATH:'/usr/bin:/bin',LC_ALL:'C'},encoding:'utf8',timeout:60000
 });
 let started=false,client;
 async function close(){
  try{await client?.end()}
  finally{
   if(started)run('pg_ctl','-D',data,'-m','fast','-w','stop');
   rmSync(dir,{recursive:true,force:true});
  }
 }
 try{
  assert.match(run('postgres','--version'),/PostgreSQL\) 17\.12\b/);
  const password=randomBytes(32).toString('hex'),pwfile=join(dir,'initial-password');
  writeFileSync(pwfile,password+'\n',{mode:0o600});
  run('initdb','-D',data,'-U','rehearsal','-E','UTF8','--locale=C',
   '--auth-local=reject','--auth-host=scram-sha-256','--pwfile',pwfile,'--no-sync');
  unlinkSync(pwfile);
  const port=randomInt(20000,49000);
  run('pg_ctl','-D',data,'-l',join(dir,'server.log'),'-w','-o',
   "-c listen_addresses=127.0.0.1 -c unix_socket_directories='' -p "+port,'start');
  started=true;
  client=new Client({host:'127.0.0.1',port,user:'rehearsal',database:'postgres',password,
   ssl:false,connectionTimeoutMillis:5000});
  await client.connect();
  const {rows:[server]}=await client.query("select current_setting('server_version_num') as version, inet_server_addr()='127.0.0.1'::inet as local");
  assert.deepEqual(server,{version:'170012',local:true});
  console.log('Native PostgreSQL 17.12 on loopback only');
  return {exec:sql=>client.query(sql),query:(sql,params)=>client.query(sql,params),close};
 }catch(error){
  if(!started&&existsSync(join(dir,"server.log")))console.error(readFileSync(join(dir,"server.log"),"utf8"));
  await close();
  throw error;
 }
}
