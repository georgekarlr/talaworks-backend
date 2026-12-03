import type {TransferPool,TransactionConnection} from './transfer-repository.ts';
import type {CleanupBinding} from './byos-cleanup-config.ts';
import {parseCleanupWork,sameCleanupWork,type CleanupWork,type MultipartCleanupRepository} from './multipart-cleanup.ts';
const fail=():never=>{throw Error('MULTIPART_CLEANUP_REPOSITORY_UNAVAILABLE');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
// Candidate only: SQL functions are deliberately ungranted. Do not register
// in the cleanup runtime until its narrow TLS wrappers have been verified.
export function createMultipartCleanupRepository(pool:TransferPool,binding:CleanupBinding):MultipartCleanupRepository{
 const {destinationId,fingerprint,mode}=binding;
 if(!id(destinationId)||!/^[0-9a-f]{64}$/.test(fingerprint)||!(mode==='byos'||mode==='talaworks_managed'))return fail();
 async function tx<T>(work:(c:TransactionConnection)=>Promise<T>){
  const c=await pool.connect();let destroy=false;
  try{
   await c.query('BEGIN');await c.query('SET LOCAL ROLE tw_attachment_cleanup');
   await c.query("SET LOCAL statement_timeout = '10s'");await c.query("SET LOCAL lock_timeout = '5s'");
   const result=await work(c);await c.query('COMMIT');return result;
  }catch{destroy=true;try{await c.query('ROLLBACK');}catch{}return fail();}
  finally{c.release(destroy);}
 }
 function scoped(w:CleanupWork,sessionId:string){
  if(w.target.sessionId!==sessionId||w.target.destinationId!==destinationId||w.mode!==mode||w.fingerprint!==fingerprint)return fail();
  return w;
 }
 async function value(c:TransactionConnection,sql:string,args:readonly unknown[]){
  const q=await c.query(sql,args);if(q.rows.length!==1)return fail();return parseCleanupWork(q.rows[0].value);
 }
 return {
  begin:sessionId=>tx(async c=>{
   if(!id(sessionId))return fail();
   return scoped(await value(c,'SELECT tw_identity.multipart_begin_cleanup($1::uuid,$2::uuid,$3::text,$4::text) AS value',[sessionId,destinationId,fingerprint,mode]),sessionId);
  }),
  recordAbsent:raw=>{
   const w=parseCleanupWork(raw),t=w.target;
   scoped(w,t.sessionId);
   if(w.cleanupKey===null||w.cleanupKind===null||w.providerId===null||!['cancel','delete','verify_absence'].includes(w.action))return fail();
   return tx(async c=>{
    const saved=scoped(await value(c,'SELECT tw_identity.multipart_record_cleanup_absent($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::text,$8::text,$9::text) AS value',[t.sessionId,w.cleanupKey,w.transferAttemptId,t.objectId,destinationId,fingerprint,mode,w.providerId,w.cleanupKind]),t.sessionId);
    if(saved.action!=='confirmed'||!sameCleanupWork(w,saved))return fail();
    return saved;
   });
  }
 };
}
