import type {TransferPool,TransactionConnection} from './transfer-repository.ts';
import type {CleanupBinding} from './byos-cleanup-config.ts';
import {parseCleanupWork} from './multipart-cleanup.ts';
import {parseRecoveryWork,parseReleaseReceipt,checkRecoveredProgress,type MultipartRecoveryRepository} from './multipart-recovery.ts';
const fail=():never=>{throw Error('MULTIPART_RECOVERY_REPOSITORY_UNAVAILABLE');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
// Calls only the restricted TLS worker wrappers; no scheduler registration.
export function createMultipartRecoveryRepository(pool:TransferPool,binding:CleanupBinding):MultipartRecoveryRepository{
 const {destinationId,fingerprint,mode}=binding;
 if(!id(destinationId)||!/^[a-f0-9]{64}$/.test(fingerprint)||!(mode==='byos'||mode==='talaworks_managed'))return fail();
 async function tx<T>(work:(c:TransactionConnection)=>Promise<T>){
  const c=await pool.connect();let destroy=false;
  try{
   await c.query('BEGIN');await c.query('SET LOCAL ROLE tw_attachment_cleanup');
   await c.query("SET LOCAL statement_timeout = '10s'");await c.query("SET LOCAL lock_timeout = '5s'");
   const result=await work(c);await c.query('COMMIT');return result;
  }catch{destroy=true;try{await c.query('ROLLBACK');}catch{}return fail();}
  finally{c.release(destroy);}
 }
 function scope(w:ReturnType<typeof parseCleanupWork>,sessionId:string){
  if(w.target.sessionId!==sessionId||w.target.destinationId!==destinationId||w.mode!==mode||w.fingerprint!==fingerprint)return fail();
  return w;
 }
 async function value(c:TransactionConnection,sql:string,args:readonly unknown[]){
  const q=await c.query(sql,args);if(q.rows.length!==1)return fail();return q.rows[0].value;
 }
 return {
  target:sessionId=>tx(async c=>{
   if(!id(sessionId))return fail();
   const r=parseRecoveryWork(await value(c,'SELECT tw_identity.worker_multipart_recovery_target($1::uuid,$2::uuid,$3::text,$4::text) AS value',[sessionId,destinationId,fingerprint,mode]));
   scope(r.work,sessionId);return r;
  }),
  record:(raw,providerId)=>{
   const r=parseRecoveryWork(raw),w=r.work,t=w.target;
   scope(w,t.sessionId);
   if(r.kind==='none'||!opaque(providerId)||w.providerId!==null&&w.providerId!==providerId)return fail();
   const i=r.intent;
   return tx(async c=>checkRecoveredProgress(await value(c,'SELECT tw_identity.worker_multipart_record_recovered($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text,$6::text,$7::text,$8::text,$9::uuid,$10::integer,$11::bigint,$12::text,$13::text) AS value',[t.sessionId,w.transferAttemptId,t.objectId,destinationId,fingerprint,mode,r.kind,providerId,r.partAttemptId,i?.partNumber??null,r.kind==='finish'?t.bytes:i?.bytes??null,i?.sha1??null,r.kind==='finish'?t.sha256:i?.sha256??null]),r));
  },
  release:raw=>{
   const w=parseCleanupWork(raw),t=w.target;
   scope(w,t.sessionId);
   if(w.action!=='confirmed'||!w.cleanupKey||!w.cleanupKind||!w.providerId)return fail();
   return tx(async c=>parseReleaseReceipt(await value(c,'SELECT tw_identity.worker_multipart_release_capacity($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::text,$8::text,$9::text) AS value',[t.sessionId,w.cleanupKey,w.transferAttemptId,t.objectId,destinationId,fingerprint,mode,w.providerId,w.cleanupKind]),w));
  }
 };
}
