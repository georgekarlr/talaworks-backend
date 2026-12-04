import {protectedFile} from '../storage/attachment-runtime-config.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig,type DestinationMode} from '../storage/destination-manifest.ts';
import {createB2Access,type B2Config} from '../storage/b2-private-store.ts';
type Env=Record<string,string|undefined>;
type Purpose='transfer'|'cleanup';
const fail=():never=>{throw Error('MULTIPART_PROVIDER_UNCONFIRMED');};
const sources={
 talaworks_managed:{transfer:'TALAWORKS_ATTACHMENT_DESTINATIONS_FILE',cleanup:'TALAWORKS_MULTIPART_MANAGED_CLEANUP_FILE'},
 byos:{transfer:'TALAWORKS_BYOS_TRANSFER_FILE',cleanup:'TALAWORKS_MULTIPART_BYOS_CLEANUP_FILE'}
} as const;
// Use existing protected configuration, not a new credential format.
// Probe one explicitly selected destination and purpose; never sweep keys.
export function providerProbeConfig(env:Env,mode:DestinationMode,purpose:Purpose,destinationId:string,read=protectedFile):B2Config{
 if(!(mode==='talaworks_managed'||mode==='byos')||!(purpose==='transfer'||purpose==='cleanup')||
 !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(destinationId)||
 env.TALAWORKS_MULTIPART_PROVIDER_PROBE_REVIEWED!=='true'||
 env.NODE_TLS_REJECT_UNAUTHORIZED!==undefined&&env.NODE_TLS_REJECT_UNAUTHORIZED!=='1'||
 Object.entries(env).some(([k,v])=>k.startsWith('TALAWORKS_')&&k.endsWith('_ENABLED')&&v!==undefined&&v!=='false'))return fail();
 const file=env[sources[mode][purpose]];
 if(!file)return fail();
 // Disallow obvious reuse across purposes/configured destinations, including legacy cleanup.
 const otherSources=[sources.talaworks_managed.transfer,sources.talaworks_managed.cleanup,sources.byos.transfer,sources.byos.cleanup,'TALAWORKS_MANAGED_CLEANUP_FILE','TALAWORKS_BYOS_CLEANUP_FILE'].filter(k=>k!==sources[mode][purpose]);
 if(otherSources.some(k=>env[k]===file))return fail();
 const raw:unknown=JSON.parse(read(file,purpose==='transfer'?65536:16384));
 if(purpose==='transfer'&&(!Array.isArray(raw)||raw.length<1||raw.length>32))return fail();
 const entries=(purpose==='transfer'?raw as unknown[]:[raw]).map(parseScopedByosKeyConfig);
 if(new Set(entries.map(e=>e.destinationId)).size!==entries.length)return fail();
 const selected=entries.find(e=>e.destinationId===destinationId);
 if(!selected)return fail();
 return byosTransferAdapterConfig(selected);
}
export async function runMultipartProviderProbe(args:readonly string[],env:Env,http:typeof fetch=fetch,read=protectedFile,signal=AbortSignal.timeout(30000)){
 if(args.length!==4||!(args[0]==='talaworks_managed'||args[0]==='byos')||!(args[1]==='transfer'||args[1]==='cleanup')||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(args[2])||args[3]!=='--confirm')return {exitCode:64,message:'Usage: verify-multipart-provider <talaworks_managed|byos> <transfer|cleanup> <destination-uuid> --confirm'};
 try{
  if(signal.aborted)return fail();
  const config=providerProbeConfig(env,args[0],args[1],args[2],read);
  // Reuse the exact authorization and private bucket checks of the adapters.
  // The probe itself performs only authorize_account and list_buckets.
  const cleanup=args[1]==='cleanup';
  await createB2Access(config,http,cleanup,!cleanup,cleanup).authorize(signal);
  if(signal.aborted)return fail();
  return {exitCode:0,message:'Multipart provider key scope and private bucket verified; upload and cleanup not verified.'};
 }catch{return {exitCode:1,message:'Multipart provider verification unconfirmed; inspect authorized deployment configuration.'};}
}
