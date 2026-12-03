import type {CleanupBinding} from './byos-cleanup-config.ts';
import type {TransferPool,TransactionConnection} from './transfer-repository.ts';
import type {CleanupRepository,CleanupTarget} from './attachment-cleanup.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const generation=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const fail=():never=>{throw Error('CLEANUP_REPOSITORY_UNAVAILABLE');};
type CleanupKind='applicant'|'output';
export function createCleanupRepository(pool:TransferPool,binding:CleanupBinding,kind:CleanupKind='applicant'):CleanupRepository{
 if(kind!=='applicant'&&kind!=='output')return fail();
 const targetSql=kind==='output'?'SELECT tw_identity.service_bound_output_cleanup_target($1::uuid,$2::uuid,$3::text,$4::text) AS value':'SELECT tw_identity.bound_storage_cleanup_target($1::uuid,$2::uuid,$3::text,$4::text) AS value';
 const finishSql=kind==='output'?'SELECT tw_identity.service_finish_bound_output_cleanup($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::text,$7::text)':'SELECT tw_identity.finish_bound_storage_cleanup($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::text,$7::text)';
 if(!id(binding.destinationId)||typeof binding.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(binding.fingerprint))return fail();
 const {destinationId,fingerprint,mode}=binding;
 if(mode!=='byos'&&mode!=='talaworks_managed')return fail();
 async function tx<T>(work:(c:TransactionConnection)=>Promise<T>){
  const c=await pool.connect();let destroy=false;
  try{
   await c.query('BEGIN');await c.query('SET LOCAL ROLE tw_attachment_cleanup');
   await c.query("SET LOCAL statement_timeout = '10s'");await c.query("SET LOCAL lock_timeout = '5s'");
   const result=await work(c);await c.query('COMMIT');return result;
  }catch{destroy=true;try{await c.query('ROLLBACK');}catch{}return fail();}
  finally{c.release(destroy);}
 }
 return {
  target:reservationId=>tx(async c=>{
   if(!id(reservationId))return fail();
   const r=await c.query(targetSql,[reservationId,destinationId,fingerprint,mode]);
   const p=r.rows[0]?.value as Partial<CleanupTarget>|undefined;
   if(r.rows.length!==1||!p||typeof p!=='object'||Array.isArray(p)||Object.keys(p).sort().join(',')!=='cleanupKey,destinationId,generation,objectId,reservationId'||p.reservationId!==reservationId||!id(p.cleanupKey)||p.destinationId!==destinationId||!id(p.objectId)||!generation(p.generation))return fail();
   return {reservationId,cleanupKey:p.cleanupKey,destinationId:p.destinationId,objectId:p.objectId,generation:p.generation};
  }),
  finish:t=>tx(async c=>{
   if(t.destinationId!==destinationId||!id(t.reservationId)||!id(t.cleanupKey)||!id(t.objectId)||!generation(t.generation))return fail();
   await c.query(finishSql,[t.reservationId,t.cleanupKey,t.objectId,t.generation,destinationId,fingerprint,mode]);
  }),
 };
}
