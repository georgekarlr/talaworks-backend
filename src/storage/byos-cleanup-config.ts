import {protectedFile} from './attachment-runtime-config.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig,destinationFingerprint,type DestinationMode} from './destination-manifest.ts';
import type {RestrictedPoolConfig} from './restricted-pool.ts';
import type {B2Config} from './b2-private-store.ts';
type Env=Record<string,string|undefined>;
export type CleanupBinding={destinationId:string;fingerprint:string;mode:DestinationMode};
export type ByosCleanupConfig={db:RestrictedPoolConfig;binding:CleanupBinding;store:B2Config};
const fail=():never=>{throw Error('BYOS_CLEANUP_CONFIGURATION_INVALID');};
export function boundCleanupConfig(env:Env,mode:DestinationMode,read=protectedFile):ByosCleanupConfig|null{
 if(mode!=='byos'&&mode!=='talaworks_managed')return fail();
 const prefix=mode==='byos'?'TALAWORKS_BYOS_CLEANUP':'TALAWORKS_MANAGED_CLEANUP';
 const flag=env[prefix+'_ENABLED']??'false';
 if(flag==='false')return null;
 if(flag!=='true'||env[prefix+'_REVIEWED']!=='true')return fail();
 const url=new URL(env.SUPABASE_URL??'');
 if(url.protocol!=='https:'||!/^([a-z0-9]{20})\.supabase\.co$/.test(url.hostname)||url.port||url.username||url.password||url.pathname!=='/'||url.search||url.hash)return fail();
 const password=read(env.TALAWORKS_CLEANUP_DB_PASSWORD_FILE??'',4096).trim();
 const ca=read(env.TALAWORKS_CLEANUP_DB_CA_FILE??'',65536);
 if(password.length<20||/[\u0000-\u001f\u007f]/.test(password)||!ca.includes('-----BEGIN CERTIFICATE-----'))return fail();
 const raw:unknown=JSON.parse(read(env[prefix+'_FILE']??'',16384));
 const config=parseScopedByosKeyConfig(raw);
 return {db:{host:'db.'+url.hostname,port:5432,database:'postgres',user:'tw_attachment_cleanup_login',password,ca},
 binding:{destinationId:config.destinationId,fingerprint:destinationFingerprint(mode,config),mode},store:byosTransferAdapterConfig(config)};
}

export const byosCleanupConfig=(env:Env,read=protectedFile)=>boundCleanupConfig(env,'byos',read);
