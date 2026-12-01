import {buildDestinationManifest,byosTransferAdapterConfig,type RuntimeDestination} from './destination-manifest.ts';
import {createAttachmentService} from '../http/attachment-service.ts';
import {createB2PrivateStore,verifyManagedDestination} from './b2-private-store.ts';
import {createLocalContentScanner} from './content-scanner-client.ts';
import {attachmentRuntimeConfig} from './attachment-runtime-config.ts';
import type {TransferPool} from './transfer-repository.ts';
import {createRestrictedPool,type RestrictedPool} from './restricted-pool.ts';
export {createRestrictedPool} from './restricted-pool.ts';
const fail=():never=>{throw Error('ATTACHMENT_RUNTIME_NOT_READY');};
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
 let pool:RestrictedPool|undefined;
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
  const adapterConfigs=[...config.stores,...config.byosStores].map(byosTransferAdapterConfig);
  for(const store of adapterConfigs)await verifyManagedDestination(store,deadline,http);
  const stores=new Map(adapterConfigs.map(x=>[x.destinationId,createB2PrivateStore(x,http)]));
  return {service:createAttachmentService(pool,stores,scanner,env.TALAWORKS_FILE_LIFECYCLE_ENABLED==='true',manifest,{management:env.TALAWORKS_APPROVAL_OUTPUT_MANAGEMENT_ENABLED==='true',downloads:env.TALAWORKS_APPROVAL_OUTPUT_DOWNLOADS_ENABLED==='true'}),close:()=>pool!.end()};
 }catch{if(pool)await pool.end().catch(()=>{});return fail();}
}
