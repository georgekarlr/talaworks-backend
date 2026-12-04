import {protectedFile} from './attachment-runtime-config.ts';
import {boundCleanupConfig} from './byos-cleanup-config.ts';
import type {DestinationMode} from './destination-manifest.ts';
import {createRestrictedPool,type RestrictedPool} from './restricted-pool.ts';
import {createMultipartCleanupCoordinator} from './multipart-cleanup-coordinator.ts';
import {createMultipartCleanupRepository} from './multipart-cleanup-repository.ts';
import {createMultipartRecoveryRepository} from './multipart-recovery-repository.ts';
import {createB2MultipartCleanupStore} from './b2-multipart-cleanup-store.ts';

type Env=Record<string,string|undefined>;
const fail=():never=>{throw Error('MULTIPART_CLEANUP_RUNTIME_UNCONFIRMED');};
const id=(value:unknown):value is string=>typeof value==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(value);
// Separate multipart cleanup credentials: cancellation requires writeFiles,
// which the legacy cleanup adapter deliberately rejects. Reuse the protected
// file parser and restricted cleanup DB role, never the legacy provider key.
export function multipartCleanupRuntimeConfig(env:Env,mode:DestinationMode,read=protectedFile){
 if(mode!=='byos'&&mode!=='talaworks_managed')return fail();
 const base=mode==='byos'?'TALAWORKS_BYOS_CLEANUP':'TALAWORKS_MANAGED_CLEANUP';
 const prefix=mode==='byos'?'TALAWORKS_MULTIPART_BYOS_CLEANUP':'TALAWORKS_MULTIPART_MANAGED_CLEANUP';
 const flag=env[prefix+'_ENABLED']??'false';
 if(flag==='false')return null;
 if(flag!=='true'||env[prefix+'_REVIEWED']!=='true'||!env[prefix+'_FILE']||
    env[prefix+'_FILE']===env[base+'_FILE']||env[prefix+'_FILE']===env.TALAWORKS_ATTACHMENT_DESTINATIONS_FILE||
    env[prefix+'_FILE']===env.TALAWORKS_BYOS_TRANSFER_FILE)return fail();
 return boundCleanupConfig({...env,[base+'_ENABLED']:'true',[base+'_REVIEWED']:'true',[base+'_FILE']:env[prefix+'_FILE']},mode,read);
}
// Explicit one-session worker entry point; no scheduler, sweep, HTTP endpoint,
// or automatic retry. DB admission precedes all storage operations.
export async function runMultipartCleanupOnce(env:Env,sessionId:string,mode:DestinationMode,poolFactory=createRestrictedPool,http:typeof fetch=fetch,signal=AbortSignal.timeout(60000)){
 let pool:RestrictedPool|undefined;
 try{
  if(!id(sessionId)||signal.aborted)return fail();
  const config=multipartCleanupRuntimeConfig(env,mode);
  if(!config)return fail();
  pool=poolFactory(config.db);
  const store=createB2MultipartCleanupStore(config.store,http);
  const cleanup=createMultipartCleanupRepository(pool,config.binding);
  const recovery=createMultipartRecoveryRepository(pool,config.binding);
  const run=createMultipartCleanupCoordinator(config.binding,cleanup,recovery,store);
  return await run(sessionId,signal);
 }catch{return fail();}
 finally{if(pool)await pool.end().catch(()=>{});}
}
