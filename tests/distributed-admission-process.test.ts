import test from 'node:test';
import assert from 'node:assert/strict';
import {fork} from 'node:child_process';
import {DatabaseSync} from 'node:sqlite';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {initialAdmissionRecord} from '../src/workers/distributed-admission-authority.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
test('separate processes contend for one persisted admission budget', {timeout:30000},async()=>{
 const dir=mkdtempSync(join(tmpdir(),'tw-admission-process-')),path=join(dir,'state.sqlite'),children:ReturnType<typeof fork>[]=[];
 try{
  const db=new DatabaseSync(path);db.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; CREATE TABLE admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL);');
  db.prepare('INSERT INTO admission VALUES(1,?)').run(initialAdmissionRecord({authorityId:uid(100),policy:{storageLimit:2,cleanupLimit:1,leaseMs:1000}},100));db.close();
  const jobs=Array.from({length:6},(_,i)=>{
   const p=fork(fileURLToPath(new URL('./workers/admission-process-fixture.mjs',import.meta.url)),[path,String(i+1),i<4?'write':'cleanup'],{execArgv:['--experimental-strip-types'],stdio:['ignore','ignore','inherit','ipc']});children.push(p);
   let ready!:()=>void;const started=new Promise<void>(r=>{ready=r;});
   const done=new Promise<{code:string;fence?:number}>((resolve,reject)=>{
    let result:{code:string;fence?:number}|undefined;
    p.on('message',(m:unknown)=>{const v=m as {ready?:boolean;code?:string;fence?:number};if(v.ready===true)ready();else if(typeof v.code==='string')result={code:v.code,fence:v.fence};});
    p.once('error',reject);p.once('exit',code=>{if(code===0&&result)resolve(result);else reject(Error('fixture process failed'));});
   });
   // Attach a rejection handler immediately so early exit cannot go unhandled.
   void done.catch(()=>{});
   return {started:Promise.race([started,done.then(()=>{throw Error('fixture exited before barrier');})]),done,p};
  });
  await Promise.all(jobs.map(j=>j.started));for(const j of jobs)j.p.send({start:true});
  const results=await Promise.all(jobs.map(j=>j.done));
  assert.equal(results.slice(0,4).filter(r=>r.code==='granted').length,2);
  assert.equal(results.slice(4).filter(r=>r.code==='granted').length,1);
  assert.equal(results.filter(r=>r.code==='denied').length,3);
  assert.deepEqual(results.filter(r=>r.code==='granted').map(r=>r.fence).sort(),[1,2,3]);
  const reopened=new DatabaseSync(path);
  try{const row=JSON.parse(String(reopened.prepare('SELECT value FROM admission WHERE id=1').get()!.value));assert.equal(row.revision,6);assert.equal(row.state.nextFence,4);assert.equal(row.state.leases.length,3);}finally{reopened.close();}
 }finally{for(const p of children)if(p.exitCode===null&&p.signalCode===null)p.kill();rmSync(dir,{recursive:true,force:true});}
});
