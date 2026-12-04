import {protectedFile} from '../storage/attachment-runtime-config.ts';
import {createRestrictedPool,type RestrictedPool,type RestrictedPoolConfig} from '../storage/restricted-pool.ts';
import type {TransactionConnection} from '../storage/transfer-repository.ts';
type Env=Record<string,string|undefined>;
export type ProbeMode='api'|'cleanup';
const fail=():never=>{throw Error('RESTRICTED_TLS_UNCONFIRMED');};
const identities={
 api:{login:'tw_attachment_api_login',role:'tw_attachment_service',other:'tw_attachment_cleanup',limit:2,secretPrefix:'TALAWORKS_ATTACHMENT_DB'},
 cleanup:{login:'tw_attachment_cleanup_login',role:'tw_attachment_cleanup',other:'tw_attachment_service',limit:1,secretPrefix:'TALAWORKS_CLEANUP_DB'}
} as const;
const expected={api:["attachment_bind_runtime(jsonb)","attachment_runtime_preflight(uuid[])","commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)","record_attachment_stored(uuid,uuid,uuid,text)","service_attachment_read_target(uuid,uuid)","service_claim_attachment(uuid,uuid,integer)","service_claim_output_attachment(uuid,uuid,uuid,integer)","service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)","service_file_command(uuid,integer,text,jsonb,uuid[])","service_file_control(uuid,uuid,uuid[])","service_file_create(uuid,uuid,integer,uuid,uuid[])","service_file_form(uuid,uuid,uuid[])","service_multipart_begin_work(uuid,uuid,uuid,integer,integer)","service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)","service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)","service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)","service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)","service_open_file_intake(uuid,uuid,integer,boolean,uuid[])","service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)","service_released_output_page(uuid,uuid,integer)","service_released_output_target(uuid,uuid)","service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)","service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)","service_staff_output_command(uuid,integer,jsonb)","service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)"],cleanup:["bound_storage_cleanup_target(uuid,uuid,text,text)","finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)","service_bound_output_cleanup_target(uuid,uuid,text,text)","service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)","worker_multipart_begin_cleanup(uuid,uuid,text,text)","worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)","worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)","worker_multipart_recovery_target(uuid,uuid,text,text)","worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)"]} as const;
// Separate explicit operator admission; does not require or turn on feature flags.
export function restrictedTlsProbeConfig(env:Env,mode:ProbeMode,read=protectedFile):RestrictedPoolConfig{
 if(!(mode==='api'||mode==='cleanup')||env.TALAWORKS_RESTRICTED_TLS_PROBE_REVIEWED!=='true')return fail();
 if(Object.entries(env).some(([k,v])=>k.startsWith('TALAWORKS_')&&k.endsWith('_ENABLED')&&v!==undefined&&v!=='false'))return fail();
 const url=new URL(env.SUPABASE_URL??'');
 if(url.protocol!=='https:'||!/^([a-z0-9]{20})\.supabase\.co$/.test(url.hostname)||url.port||url.username||url.password||url.pathname!=='/'||url.search||url.hash)return fail();
 const id=identities[mode],password=read(env[id.secretPrefix+'_PASSWORD_FILE']??'',4096).trim(),ca=read(env[id.secretPrefix+'_CA_FILE']??'',65536);
 if(password.length<20||/[\u0000-\u001f\u007f]/.test(password)||!ca.includes('-----BEGIN CERTIFICATE-----'))return fail();
 return {host:'db.'+url.hostname,port:5432,database:'postgres',user:id.login,password,ca};
}
const contextSql="SELECT session_user AS login, current_user AS role, pg_backend_pid() AS pid, current_database() AS db, coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}') AS claims, coalesce(current_setting('request.jwt.claim.sub',true),'') AS subject, coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]') AS manifest, coalesce(current_setting('tw.connection_probe',true),'') AS probe";
async function row(c:TransactionConnection,sql:string,params?:readonly unknown[]){
 const q=await c.query(sql,params);
 if(q.rows.length!==1)return fail();
 return q.rows[0];
}
function checkContext(r:Record<string,unknown>,login:string,role:string,pid:number,probe=''){
 if(r.login!==login||r.role!==role||r.pid!==pid||r.db!=='postgres'||r.claims!=='{}'||r.subject!==''||r.manifest!=='[]'||r.probe!==probe)return fail();
}
const privilegesSql="SELECT count(*)::int AS violations FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('tw_identity','auth','storage','public','vault','realtime','supabase_migrations') AND c.relkind IN ('r','p','v','m','f') AND (has_table_privilege(current_user,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(current_user,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))";
const functionSql="SELECT p.proname||'('||replace(pg_catalog.oidvectortypes(p.proargtypes),' ','')||')' AS signature FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='tw_identity' AND has_function_privilege(current_user,p.oid,'EXECUTE') ORDER BY 1";
async function checkPrivileges(c:TransactionConnection,allow:readonly string[]){
 if((await row(c,privilegesSql)).violations!==0)return fail();
 if((await row(c,"SELECT count(*)::int AS violations FROM pg_catalog.pg_namespace n WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND has_schema_privilege(current_user,n.oid,'CREATE')")).violations!==0)return fail();
 const actual=(await c.query(functionSql)).rows.map(r=>r.signature);
 if(JSON.stringify(actual.sort())!==JSON.stringify([...allow].sort()))return fail();
}
async function denied(c:TransactionConnection,sql:string){
 await c.query('SAVEPOINT probe_denial');
 let rejected=false;
 try{await c.query(sql);}catch(e){if((e as {code?:string})?.code!=='42501')return fail();rejected=true;}
 if(!rejected)return fail();
 await c.query('ROLLBACK TO SAVEPOINT probe_denial');
 await c.query('RELEASE SAVEPOINT probe_denial');
}
// No application business function invocations, provider operations or user rows.
// One connection, read-only transaction, fixed SQL, explicit rollback and disposal.
export async function verifyRestrictedTls(pool:RestrictedPool,mode:ProbeMode){
 if(!(mode==='api'||mode==='cleanup'))return fail();
 const id=identities[mode];let c:TransactionConnection|undefined;
 try{
  c=await pool.connect();
  await c.query('BEGIN READ ONLY');
  await c.query("SET LOCAL statement_timeout = '10s'");
  await c.query("SET LOCAL lock_timeout = '5s'");
  const before=await row(c,contextSql),pid=before.pid;
  if(typeof pid!=='number'||!Number.isInteger(pid)||pid<1)return fail();
  checkContext(before,id.login,id.login,pid);
  if((await row(c,"SELECT coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) AS tls")).tls!==true)return fail();
  const attributes=await row(c,"SELECT rolcanlogin AND NOT (rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls) AND rolconnlimit=$1 AS restricted FROM pg_catalog.pg_roles WHERE rolname=session_user",[id.limit]);
  if(attributes.restricted!==true)return fail();
  const members=await c.query("SELECT r.rolname AS role, m.admin_option AS admin, m.inherit_option AS inherit, m.set_option AS can_set FROM pg_catalog.pg_auth_members m JOIN pg_catalog.pg_roles r ON r.oid=m.roleid JOIN pg_catalog.pg_roles u ON u.oid=m.member WHERE u.rolname=session_user");
  if(members.rows.length!==1||members.rows[0].role!==id.role||members.rows[0].admin!==false||members.rows[0].inherit!==false||members.rows[0].can_set!==true)return fail();
  if((await row(c,"SELECT count(*)::int AS violations FROM pg_catalog.pg_roles WHERE rolname NOT IN (session_user,$1) AND pg_has_role(session_user,oid,'MEMBER')",[id.role])).violations!==0)return fail();
  await checkPrivileges(c,[]);
  await denied(c,'SELECT 1 FROM tw_identity.multipart_upload_sessions WHERE false');
  await denied(c,mode==='api'?'SET LOCAL ROLE tw_attachment_cleanup':'SET LOCAL ROLE tw_attachment_service');
  await c.query(mode==='api'?'SET LOCAL ROLE tw_attachment_service':'SET LOCAL ROLE tw_attachment_cleanup');
  checkContext(await row(c,contextSql),id.login,id.role,pid);
  await checkPrivileges(c,expected[mode]);
  await denied(c,'SELECT 1 FROM tw_identity.multipart_upload_sessions WHERE false');
  await denied(c,'SELECT 1 FROM auth.users WHERE false');
  await c.query("SELECT set_config('tw.connection_probe','verified',true)");
  checkContext(await row(c,contextSql),id.login,id.role,pid,'verified');
  await c.query('ROLLBACK');
  checkContext(await row(c,contextSql),id.login,id.login,pid);
 }catch{return fail();}
 finally{if(c){try{await c.query('ROLLBACK');}catch{}c.release(true);}}
}
export async function runRestrictedTlsProbe(args:readonly string[],env:Env,poolFactory=createRestrictedPool,read=protectedFile){
 if(args.length!==2||!(args[0]==='api'||args[0]==='cleanup')||args[1]!=='--confirm')return {exitCode:64,message:'Usage: verify-restricted-tls <api|cleanup> --confirm'};
 let pool:RestrictedPool|undefined;let success=false;
 try{pool=poolFactory(restrictedTlsProbeConfig(env,args[0],read));await verifyRestrictedTls(pool,args[0]);success=true;}catch{}
 finally{if(pool)try{await pool.end();}catch{success=false;}}
 return success?{exitCode:0,message:'Restricted TLS connection and role boundary verified; application activation not verified.'}:{exitCode:1,message:'Restricted TLS verification unconfirmed; inspect authorized deployment configuration.'};
}
