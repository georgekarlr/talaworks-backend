import type {RestrictedPoolConfig} from '../storage/restricted-pool.ts';
export type WorkerDbMode='api'|'cleanup';
type Bindings=Readonly<Record<string,unknown>>;
const fail=():never=>{throw Error('WORKER_DATABASE_UNCONFIRMED');};
const keys={api:{password:'TALAWORKS_ATTACHMENT_DB_PASSWORD',ca:'TALAWORKS_ATTACHMENT_DB_CA',user:'tw_attachment_api_login'},cleanup:{password:'TALAWORKS_CLEANUP_DB_PASSWORD',ca:'TALAWORKS_CLEANUP_DB_CA',user:'tw_attachment_cleanup_login'}} as const;
function bounded(value:unknown,max:number){
 if(typeof value!=='string'||value.length<1||value.length>max||new TextEncoder().encode(value).length>max)return fail();
 return value;
}
// Connection-only candidate. Read explicitly selected env bindings; never
// process.env, a filesystem path, connection URL or a privileged fallback.
export function workerDatabaseConfig(env:Bindings,mode:WorkerDbMode):RestrictedPoolConfig|null{
 if(mode!=='api'&&mode!=='cleanup')return fail();
 if(env.TALAWORKS_WORKER_DB_PROBE_REVIEWED===undefined||env.TALAWORKS_WORKER_DB_PROBE_REVIEWED==='false')return null;
 if(env.TALAWORKS_WORKER_DB_PROBE_REVIEWED!=='true')return fail();
 if(Object.entries(env).some(([key,value])=>key.startsWith('TALAWORKS_')&&key.endsWith('_ENABLED')&&value!==undefined&&value!=='false'))return fail();
 const selected=keys[mode],other=keys[mode==='api'?'cleanup':'api'];
 if(env[other.password]!==undefined||env[other.ca]!==undefined||
    env.NODE_TLS_REJECT_UNAUTHORIZED!==undefined&&env.NODE_TLS_REJECT_UNAUTHORIZED!=='1')return fail();
 const url=new URL(bounded(env.SUPABASE_URL,256));
 if(url.protocol!=='https:'||!/^[a-z0-9]{20}\.supabase\.co$/.test(url.hostname)||url.username||url.password||url.port||url.pathname!=='/'||url.search||url.hash)return fail();
 const password=bounded(env[selected.password],4096),ca=bounded(env[selected.ca],65536);
 if(password.length<20||password.trim()!==password||/[\u0000-\u001f\u007f]/.test(password)||!ca.includes('-----BEGIN CERTIFICATE-----')||!ca.includes('-----END CERTIFICATE-----'))return fail();
 return {host:'db.'+url.hostname,port:5432,database:'postgres',user:selected.user,password,ca};
}
