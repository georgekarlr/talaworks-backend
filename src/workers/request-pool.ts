import type {RestrictedPool,RestrictedPoolConfig} from '../storage/restricted-pool.ts';
import type {TransactionConnection} from '../storage/transfer-repository.ts';
type DriverClient={
 connect():Promise<unknown>;
 query(sql:string,params?:unknown[]):Promise<{rows:Record<string,unknown>[]}>;
 end():Promise<void>;
 on(event:'error',handler:()=>void):unknown;
 connection?:{stream?:unknown};
};
export type WorkerClientFactory=(options:Record<string,unknown>)=>DriverClient;
const fail=():never=>{throw Error('WORKER_DATABASE_UNCONFIRMED');};
// One physical connection per checkout; no global client/pool, no concurrent
// checkout within a request, and no reuse after a transaction or failure.
export function createWorkerRequestPool(config:RestrictedPoolConfig,makeClient:WorkerClientFactory):RestrictedPool{
 if(!/^db\.[a-z0-9]{20}\.supabase\.co$/.test(config.host)||config.port!==5432||config.database!=='postgres'||
    !(config.user==='tw_attachment_api_login'||config.user==='tw_attachment_cleanup_login')||
    typeof config.password!=='string'||config.password.length<20||typeof config.ca!=='string'||!config.ca.includes('-----BEGIN CERTIFICATE-----'))return fail();
 const options={host:config.host,port:5432,database:'postgres',user:config.user,password:config.password,
  ssl:{ca:config.ca,rejectUnauthorized:true,servername:config.host},connectionTimeoutMillis:5000,
  statement_timeout:10000,query_timeout:12000,application_name:config.user==='tw_attachment_api_login'?'talaworks_attachment_api':'talaworks_attachment_cleanup'};
 let closed=false,active=false,closeFailed=false;
 let closing:Promise<void>|undefined,client:DriverClient|undefined;
 function dispose(c:DriverClient){
  if(closing)return closing;
  closing=Promise.resolve().then(()=>c.end()).catch(()=>{closeFailed=true;}).finally(()=>{client=undefined;active=false;});
  return closing;
 }
 return {
  async connect():Promise<TransactionConnection>{
   if(closed||closeFailed)return fail();
   if(closing){await closing;if(closed||active||closeFailed)return fail();closing=undefined;}
   if(active)return fail();
   active=true;
   let c:DriverClient|undefined,broken=false,released=false;
   try{
    c=makeClient({...options,ssl:{...options.ssl}});client=c;
    c.on('error',()=>{broken=true;});
    await c.connect();
    // Do not infer transport verification from a successful socket or SQL
    // query. Reject unsupported/missing TLS introspection on this candidate.
    const stream=c.connection?.stream;
    if(closed||broken||!stream||typeof stream!=='object'||
      !('encrypted' in stream)||stream.encrypted!==true||
      !('authorized' in stream)||stream.authorized!==true)return fail();
    const r=await c.query("SELECT session_user AS login, current_user AS role, current_database() AS db, coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) AS tls");
    if(closed||broken||r.rows.length!==1||r.rows[0].login!==config.user||r.rows[0].role!==config.user||r.rows[0].db!=='postgres'||r.rows[0].tls!==true)return fail();
    const checked=c;
    return {
     async query(sql,params){
      if(closed||released||broken)return fail();
      return checked.query(sql,params?[...params]:undefined);
     },
     release(){
      if(released)return;
      released=true;void dispose(checked);
     }
    };
   }catch{
    if(c)await dispose(c);else active=false;
    return fail();
   }
  },
  async end(){
   closed=true;
   // Called by the owner only after work completes. If a caller leaked a
   // checkout, close it rather than leave a socket in another invocation.
   if(client)await dispose(client);
   if(closing)await closing;
   if(closeFailed)return fail();
  }
 };
}
