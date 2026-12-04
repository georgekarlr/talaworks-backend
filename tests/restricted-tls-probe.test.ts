import test from 'node:test';
import assert from 'node:assert/strict';
import {restrictedTlsProbeConfig,runRestrictedTlsProbe,verifyRestrictedTls,type ProbeMode} from '../src/ops/restricted-tls-probe.ts';
import type {RestrictedPool} from '../src/storage/restricted-pool.ts';
const env={TALAWORKS_RESTRICTED_TLS_PROBE_REVIEWED:'true',SUPABASE_URL:'https://abcdefghijklmnopqrst.supabase.co',TALAWORKS_ATTACHMENT_DB_PASSWORD_FILE:'api-password',TALAWORKS_ATTACHMENT_DB_CA_FILE:'api-ca',TALAWORKS_CLEANUP_DB_PASSWORD_FILE:'cleanup-password',TALAWORKS_CLEANUP_DB_CA_FILE:'cleanup-ca'};
const read=(p:string)=>p.endsWith('-password')?'x'.repeat(32):'-----BEGIN CERTIFICATE-----';
const signatures={api:["attachment_bind_runtime(jsonb)","attachment_runtime_preflight(uuid[])","commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)","record_attachment_stored(uuid,uuid,uuid,text)","service_attachment_read_target(uuid,uuid)","service_claim_attachment(uuid,uuid,integer)","service_claim_output_attachment(uuid,uuid,uuid,integer)","service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)","service_file_command(uuid,integer,text,jsonb,uuid[])","service_file_control(uuid,uuid,uuid[])","service_file_create(uuid,uuid,integer,uuid,uuid[])","service_file_form(uuid,uuid,uuid[])","service_multipart_begin_work(uuid,uuid,uuid,integer,integer)","service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)","service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)","service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)","service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)","service_open_file_intake(uuid,uuid,integer,boolean,uuid[])","service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)","service_released_output_page(uuid,uuid,integer)","service_released_output_target(uuid,uuid)","service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)","service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)","service_staff_output_command(uuid,integer,jsonb)","service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)"],cleanup:["bound_storage_cleanup_target(uuid,uuid,text,text)","finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)","service_bound_output_cleanup_target(uuid,uuid,text,text)","service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)","worker_multipart_begin_cleanup(uuid,uuid,text,text)","worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)","worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)","worker_multipart_recovery_target(uuid,uuid,text,text)","worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)"]};
function fixture(mode:ProbeMode,fault?:string){
 const login=mode==='api'?'tw_attachment_api_login':'tw_attachment_cleanup_login',expected=mode==='api'?'tw_attachment_service':'tw_attachment_cleanup';
 let role:string=login,probe='',released=0,closed=0;const calls:string[]=[];
 const pool:RestrictedPool={async connect(){return {async query(sql,args){
  calls.push(sql);
  if(sql.includes('session_user AS login'))return {rows:[{login,role,pid:123,db:'postgres',claims:'{}',subject:'',manifest:'[]',probe:fault==='reset'&&calls.includes('ROLLBACK')?'stale':probe}]};
  if(sql.includes('pg_stat_ssl'))return {rows:[{tls:fault!=='tls'}]};
  if(sql.includes('rolcanlogin AND'))return {rows:[{restricted:fault!=='attributes'}]};
  if(sql.includes('pg_auth_members'))return {rows:[{role:expected,admin:false,inherit:fault==='membership',can_set:true}]};
  if(sql.includes('pg_has_role'))return {rows:[{violations:0}]};
  if(sql.includes('AS violations'))return {rows:[{violations:fault==='privilege'?1:0}]};
  if(sql.includes('AS signature'))return {rows:(role===login?[]:fault==='allowlist'?['unexpected()']:signatures[mode]).map(signature=>({signature}))};
  if(sql.startsWith('SET LOCAL ROLE ')){if(sql.endsWith(expected)){role=expected;return {rows:[]};}if(fault==='cross-role')return {rows:[]};throw Object.assign(Error('private'),{code:'42501'});}
  if(sql.startsWith('SELECT 1 FROM')){if(fault==='table')return {rows:[]};throw Object.assign(Error('private'),{code:'42501'});}
  if(sql.includes("set_config('tw.connection_probe'"))probe='verified';
  if(sql==='ROLLBACK'){role=login;probe='';}
  return {rows:[]};
 },release(destroy){assert.equal(destroy,true);released++;}};},async end(){closed++;}};
 return {pool,calls,released:()=>released,closed:()=>closed};
}
test('probe configuration is independent of feature gates and selects only its own protected files',()=>{
 for(const mode of ['api','cleanup'] as const){
  const files:string[]=[];const c=restrictedTlsProbeConfig(env,mode,p=>{files.push(p);return read(p);});
  assert.equal(c.host,'db.abcdefghijklmnopqrst.supabase.co');
  assert.deepEqual(files,[mode+'-password',mode+'-ca']);
  assert.equal(c.user,mode==='api'?'tw_attachment_api_login':'tw_attachment_cleanup_login');
 }
 for(const patch of [{TALAWORKS_RESTRICTED_TLS_PROBE_REVIEWED:'false'},{TALAWORKS_MULTIPART_RUNTIME_ENABLED:'true'},{SUPABASE_URL:'https://foreign.invalid'}])assert.throws(()=>restrictedTlsProbeConfig({...env,...patch},'api',()=>{throw Error('unexpected read');}));
});
test('both identities use read-only transaction, exact allowlists, negative checks and rollback reset',async()=>{
 for(const mode of ['api','cleanup'] as const){
  const f=fixture(mode);
  const result=await runRestrictedTlsProbe([mode,'--confirm'],env,()=>f.pool,read);
  assert.equal(result.exitCode,0);assert.equal(f.released(),1);assert.equal(f.closed(),1);
  assert.equal(f.calls[0],'BEGIN READ ONLY');assert.ok(f.calls.includes('ROLLBACK'));
  assert.ok(!f.calls.some(x=>x.includes('tw_identity.service_multipart_')||x.includes('tw_identity.worker_multipart_')));
 }
});
test('fails closed on TLS, role, membership, grant, direct table, cross-role or reset mismatch',async()=>{
 for(const fault of ['tls','attributes','membership','privilege','allowlist','table','cross-role','reset']){
  const f=fixture('api',fault);
  const r=await runRestrictedTlsProbe(['api','--confirm'],env,()=>f.pool,read);
  assert.equal(r.exitCode,1,fault);assert.equal(f.released(),1);assert.equal(f.closed(),1);assert.ok(!r.message.includes('private'));
 }
});
test('missing confirmation or enabled features never open pool',async()=>{
 const no=()=>{throw Error('unexpected pool');};
 assert.equal((await runRestrictedTlsProbe(['api'],env,no,read)).exitCode,64);
 assert.equal((await runRestrictedTlsProbe(['api','--confirm'],{...env,TALAWORKS_ATTACHMENT_TRANSFER_ENABLED:'true'},no,read)).exitCode,1);
});
