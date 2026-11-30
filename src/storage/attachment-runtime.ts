import {buildDestinationManifest,byosTransferAdapterConfig,type RuntimeDestination} from './destination-manifest.ts';
import {createRequire} from 'node:module';
import {createAttachmentService} from '../http/attachment-service.ts';
import {createB2PrivateStore,verifyManagedDestination} from './b2-private-store.ts';
import {createLocalContentScanner} from './content-scanner-client.ts';
import {attachmentRuntimeConfig,type RuntimeConfig} from './attachment-runtime-config.ts';
import type {TransferPool,TransactionConnection} from './transfer-repository.ts';
type Pool=TransferPool&{end():Promise<void>};
type DriverPool={connect():Promise<{query(sql:string,params?:unknown[]):Promise<{rows:Record<string,unknown>[]}>;release(destroy?:boolean):void}>;end():Promise<void>;on(event:string,handler:()=>void):void};
const fail=():never=>{throw Error('ATTACHMENT_RUNTIME_NOT_READY');};
// Fixed optional module, never load an operator-supplied module path. Install a reviewed
// pg version in the isolated backend deployment before requesting enablement.
export function createRestrictedPool(config:RuntimeConfig):Pool{
 const {Pool:PgPool}=createRequire(import.meta.url)('pg') as {Pool:new(options:Record<string,unknown>)=>DriverPool};
 const pool=new PgPool({host:config.host,port:config.port,database:config.database,user:config.user,password:config.password,
  ssl:{ca:config.ca,rejectUnauthorized:true,servername:config.host},max:2,connectionTimeoutMillis:5000,idleTimeoutMillis:10000,
  statement_timeout:10000,query_timeout:12000,application_name:'talaworks_attachment_api'});
 pool.on('error',()=>{ /* Never log provider credentials or SQL details. Next request must recheck. */ });
 return {async connect():Promise<TransactionConnection>{const c=await pool.connect();return {query:(sql,parameters)=>c.query(sql,parameters?[...parameters]:undefined),release:destroy=>c.release(destroy)};},end:()=>pool.end()};
}
export async function preflightAttachmentDatabase(pool:TransferPool,manifest:RuntimeDestination[]){
 const c=await pool.connect();let destroy=true;
 try{
  await c.query('BEGIN');
  await c.query('SET LOCAL ROLE tw_attachment_service');
  await c.query("SET LOCAL statement_timeout = '10s'");
  const r=await c.query('SELECT tw_identity.attachment_bind_runtime($1::jsonb) AS ready',[JSON.stringify(manifest)]);
  if(r.rows.length!==1||r.rows[0].ready!==true)return fail();
  await c.query('ROLLBACK');destroy=false;
 }catch{try{await c.query('ROLLBACK');}catch{}return fail();}
 finally{c.release(destroy);}
}
export async function prepareAttachmentRuntime(env:Record<string,string|undefined>,poolFactory=createRestrictedPool,http:typeof fetch=fetch){
 let pool:Pool|undefined;
 try{
  const config=attachmentRuntimeConfig(env);if(!config)return null;
  pool=poolFactory(config);
  const manifest=buildDestinationManifest(config.stores,config.byosStores);
  await preflightAttachmentDatabase(pool,manifest);
  const scanner=createLocalContentScanner(config.scanner,http);
  // A harmless health sample, not evidence of full-format or malware detection coverage.
  const result=await scanner.scan(Buffer.from('TalaWorks scanner readiness check'),'text/plain',AbortSignal.timeout(30000));
  if(result.status!=='clean'||result.mime!=='text/plain')return fail();
  const deadline=AbortSignal.timeout(60000);
  const adapterConfigs=[...config.stores,...config.byosStores.map(byosTransferAdapterConfig)];
  for(const store of adapterConfigs)await verifyManagedDestination(store,deadline,http);
  const stores=new Map(adapterConfigs.map(x=>[x.destinationId,createB2PrivateStore(x,http)]));
  return {service:createAttachmentService(pool,stores,scanner,env.TALAWORKS_FILE_LIFECYCLE_ENABLED==='true',manifest),close:()=>pool!.end()};
 }catch{if(pool)await pool.end().catch(()=>{});return fail();}
}
