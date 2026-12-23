// CI only. Independent Node process shares the temporary SQLite fixture.
import {DatabaseSync} from 'node:sqlite';
import {createAdmissionAuthority} from '../../src/workers/distributed-admission-authority.ts';
const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const [path,number,kind]=process.argv.slice(2),n=Number(number);
const db=new DatabaseSync(path);db.exec('PRAGMA busy_timeout=10000; PRAGMA synchronous=FULL;');
const config={authorityId:uid(100),policy:{storageLimit:2,cleanupLimit:1,leaseMs:1000}};
const store={async transaction(work){
 db.exec('BEGIN IMMEDIATE');let committed=false;
 try{
  work({read:()=>db.prepare('SELECT value FROM admission WHERE id=1').get()?.value,write:raw=>{if(db.prepare('UPDATE admission SET value=? WHERE id=1').run(raw).changes!==1)throw Error('missing fixture');}});
  db.exec('COMMIT');committed=true;
 }finally{if(!committed)db.exec('ROLLBACK');}
}};
const authority=createAdmissionAuthority(config,store,()=>100,async()=>false);
try{
 process.send({ready:true});
 await new Promise(resolve=>process.once('message',resolve));
 const result=await authority.apply({type:'acquire',principalId:uid(n),sessionId:uid(n+100),leaseId:uid(n+1000),kind});
 await new Promise((resolve,reject)=>process.send({code:result.code,fence:result.lease?.fence},err=>err?reject(err):resolve()));
}finally{db.close();process.disconnect();}
