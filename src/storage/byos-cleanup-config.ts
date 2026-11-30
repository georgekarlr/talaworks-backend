import {protectedFile} from './attachment-runtime-config.ts';
import {parseScopedByosKeyConfig,byosTransferAdapterConfig} from './destination-manifest.ts';
import {byosFingerprint} from './byos-binding.ts';
import type {RestrictedPoolConfig} from './restricted-pool.ts';
import type {B2Config} from './b2-private-store.ts';
type Env=Record<string,string|undefined>;
export type CleanupBinding={destinationId:string;fingerprint:string};
export type ByosCleanupConfig={db:RestrictedPoolConfig;binding:CleanupBinding;store:B2Config};
const fail=():never=>{throw Error('BYOS_CLEANUP_CONFIGURATION_INVALID');};
export function byosCleanupConfig(env:Env,read=protectedFile):ByosCleanupConfig|null{
 const flag=env.TALAWORKS_BYOS_CLEANUP_ENABLED??'false';
 if(flag==='false')return null;
 if(flag!=='true'||env.TALAWORKS_BYOS_CLEANUP_REVIEWED!=='true')return fail();
 const url=new URL(env.SUPABASE_URL??'');
 if(url.protocol!=='https:'||!/^([a-z0-9]{20})\.supabase\.co$/.test(url.hostname)||url.port||url.username||url.password||url.pathname!=='/'||url.search||url.hash)return fail();
 const password=read(env.TALAWORKS_CLEANUP_DB_PASSWORD_FILE??'',4096).trim();
 const ca=read(env.TALAWORKS_CLEANUP_DB_CA_FILE??'',65536);
 if(password.length<20||/[\u0000-\u001f\u007f]/.test(password)||!ca.includes('-----BEGIN CERTIFICATE-----'))return fail();
 const raw:unknown=JSON.parse(read(env.TALAWORKS_BYOS_CLEANUP_FILE??'',16384));
 const config=parseScopedByosKeyConfig(raw);
 return {db:{host:'db.'+url.hostname,port:5432,database:'postgres',user:'tw_attachment_cleanup_login',password,ca},
 binding:{destinationId:config.destinationId,fingerprint:byosFingerprint(config)},store:byosTransferAdapterConfig(config)};
}
