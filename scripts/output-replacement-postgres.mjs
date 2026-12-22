// Optional two-session check. Only start a new loopback-only cluster.
// No application connection string or existing database is used.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,existsSync,appendFileSync,mkdtempSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {setTimeout as delay} from 'node:timers/promises';
import {randomUUID,createHash} from 'node:crypto';
import {Client} from 'pg';
import {createServer} from 'node:net';

async function temporaryPort(){
 const server=createServer();
 await new Promise((resolve,reject)=>server.once('error',reject).listen(0,'127.0.0.1',resolve));
 const {port}=server.address();
 await new Promise(resolve=>server.close(resolve));
 return port;
}

export async function localPostgres({separateOwner=false}={}){
 const host='127.0.0.1',port=await temporaryPort(),password=randomUUID();
 const tempRoot=mkdtempSync(join(tmpdir(),'tw-swap-'));
 let data=join(tempRoot,'cluster');
 const clients=[];
 let running=false;
 const ctl=action=>execFileSync('pg_ctl',['-D',data,'-l',join(tempRoot,'server.log'),'-w',action],{stdio:'pipe'});
 async function close(){
  await Promise.allSettled(clients.map(client=>client.end()));
  if(running)ctl('stop');
  rmSync(tempRoot,{recursive:true,force:true});
 }
 try{
  const pw=join(tempRoot,'password');
  appendFileSync(pw,password+'\n',{mode:0o600});
  const bootstrap=separateOwner?'review_bootstrap':'postgres';
  execFileSync('initdb',['-D',data,'-U',bootstrap,'--no-locale','-E','UTF8','--auth-local=scram-sha-256','--auth-host=scram-sha-256','--pwfile='+pw],{stdio:'pipe'});
  rmSync(pw);
  appendFileSync(join(data,'postgresql.conf'),"\nlisten_addresses = '127.0.0.1'\nunix_socket_directories = ''\nport = "+port+"\n");
  try{ctl('start');}catch(e){
   const log=join(tempRoot,'server.log');
   if(existsSync(log))console.error(readFileSync(log,'utf8').slice(-1000));
   throw e;
  }
  running=true;
  const connect=async(database,user='postgres')=>{
   const client=new Client({host,port,password,database,user,ssl:false,statement_timeout:10000});
   await client.connect();
   return client;
  };
  if(separateOwner){
   // The bootstrap administrator cannot give up SUPERUSER. Use a separate
   // owner for fixture setup and remove elevation before migration tests.
   const admin=await connect('postgres',bootstrap);
   try{
    await admin.query("create role postgres login superuser password '"+password+"';alter database postgres owner to postgres");
   }finally{await admin.end();}
  }
  let current='postgres';
  async function open(name){
   current=name;
   for(let n=0;n<2;n++)clients.push(await connect(name));
  }
  // Copy a closed fixture database inside this throwaway cluster only.
  async function fork(name,source=current){
   assert.match(name,/^review_[a-z_]+$/);
   assert.match(source,/^(postgres|review_[a-z_]+)$/);
   await Promise.all(clients.splice(0).map(c=>c.end()));
   const admin=await connect('template1',bootstrap);
   try{await admin.query('create database '+name+' template '+source+' owner postgres');}
   finally{await admin.end();}
   await open(name);
  }
  // The only archive input is a clean shutdown of this synthetic cluster.
  // Keep both cluster-wide roles and databases. Never overwrite a live copy.
  async function offline(operation){
   await Promise.all(clients.splice(0).map(c=>c.end()));
   ctl('stop');
   running=false;
   try{operation();}
   finally{
    ctl('start');
    running=true;
    await open(current);
   }
  }
  async function checkpoint(){
   const archive=join(tempRoot,randomUUID()+'.tar');
   const name=current;
   const digest=()=>createHash('sha256').update(readFileSync(archive)).digest('hex');
   let fingerprint;
   await offline(()=>{
    execFileSync('tar',['-cf',archive,'-C',data,'.']);
    fingerprint=digest();
   });
   return async()=>{
    assert.equal(digest(),fingerprint,'Archive changed');
    await offline(()=>{
     const target=mkdtempSync(join(tempRoot,'restore-'));
     execFileSync('tar',['-xf',archive,'-C',target]);
     data=target;
     current=name;
    });
   };
  }
  // Each simulated PostgREST call gets its own transaction and claims.
  // Change session authorization before handing the connection to the adapter.
  async function withAuthenticator(run){
   const session=await connect(current,bootstrap);
   try{
    await session.query('set session authorization authenticator');
    return await run(session);
   }finally{await session.end();}
  }
  async function reconnect(){
   await clients[0].end();
   clients[0]=await connect(current);
  }
  await open(current);
  return {query:(...args)=>clients[0].query(...args),exec:sql=>clients[0].query(sql),
   get peer(){return clients[1];},fork,checkpoint,reconnect,withAuthenticator,close};
 }catch(e){await close();throw e;}
}

export async function overlap(db,actor,first,second,rollback=false){
 await db.peer.query("select set_config('fixture.actor',$1,false)",[actor]);
 await db.exec('begin');
 let contender,winner;
 try{
  winner=await first();
  contender=second(db.peer).then(value=>({value}),error=>({error}));
  // Observe a real lock wait before allowing the first writer to finish.
  const deadline=Date.now()+4000;
  while(!(await db.query('select pg_backend_pid()=any(pg_blocking_pids($1)) waiting',[db.peer.processID])).rows[0].waiting){
   assert.ok(Date.now()<deadline,'Second writer did not wait for the draft');
   await delay(10);
  }
  await db.exec(rollback?'rollback':'commit');
 }catch(e){await db.exec('rollback');throw e;}
 return {winner,result:await contender};
}

export async function race(db,fixture){
 for(const mode of ['different keys','same key','rollback']){
  const f=await fixture(),key=randomUUID();
  const {winner,result}=await overlap(db,f.author,()=>f.replace({key}),
   session=>f.replace({key:mode==='same key'?key:randomUUID(),session}),mode==='rollback');
  if(mode==='different keys'){
   assert.equal(result.error?.code,'40001');
   assert.match(result.error.message,/replacement pending/);
  }else{
   assert.ifError(result.error);
   if(mode==='same key')assert.deepEqual(result.value,winner);
   else assert.notEqual(result.value.reservationId,winner.reservationId);
  }
  const page=await f.page();
  assert.equal(page.summary.activeCount,2);
  assert.equal(page.summary.blockingCount,1);
  assert.equal(page.items.find(i=>i.status==='reserved').reservationId,(result.value??winner).reservationId);
  assert.equal(await f.charge(),100);
  console.log('PASS concurrent replacement',mode);
 }
 const f=await fixture(),r=await f.replace(),claim=await f.claim(r.reservationId,2);
 await f.store(claim);
 const {winner,result}=await overlap(db,f.author,()=>f.commit(claim),
  session=>f.commit(claim,claim.expectedSha256,session));
 assert.equal(winner.revision,3);
 assert.equal(result.error?.code,'40001');
 assert.match(result.error.message,/revision conflict/);
 const page=await f.page();
 assert.equal(page.summary.revision,3);
 assert.deepEqual(page.items.map(i=>i.status).sort(),['committed','removal_pending']);
 assert.equal(await f.charge(),100);
 console.log('PASS concurrent duplicate verification advances the draft once');
}
