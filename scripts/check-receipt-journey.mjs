// Local HTTP fixture for the paired receipt browser tests. Only disposable
// database sessions are used. Caller identity is scoped to each transaction.
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {createApp} from '../src/http/app.ts';
import {ApiError} from '../src/http/gateway.ts';
const require=createRequire(import.meta.url);
const pkg=process.env.TALAWORKS_TEST_PGLITE||'@electric-sql/pglite';
const {PGlite}=require(pkg);
const {pgcrypto}=require(pkg+'/contrib/pgcrypto');
const {citext}=require(pkg+'/contrib/citext');
const source=file=>readFileSync(new URL('../'+file+'.sql',import.meta.url),'utf8').replace(/^\\.*$/gm,'');
const org='20000000-0000-4000-8000-000000000001';
const group='30000000-0000-4000-8000-000000000001';
const submission='60000000-0000-4000-8000-000000000201';
const receipt='70000000-0000-4000-8000-000000000201';
const applicant='fixture-only-receipt-applicant',staff='fixture-only-receipt-staff';
const actors=new Map([[applicant,'00000000-0000-4000-8000-000000000002'],[staff,'00000000-0000-4000-8000-000000000003']]);
const calls=new Map([
 ['tw_d1_my_page',['p_after']],['tw_d1_received_page',['p_org','p_after']],
 ['tw_d1_receipt_lookup',['p_receipt','p_org']],['tw_d1_my_submission',['p_id']],
 ['tw_d1_staff_detail',['p_org','p_group','p_id']],['tw_d1_my_history',['p_id']]
]);

export async function receiptFixture(){
 const db=new PGlite({extensions:{pgcrypto,citext}});
 let server;
 async function close(){
  if(server?.listening)await new Promise(resolve=>{server.close(resolve);server.closeAllConnections();});
  await db.close();
 }
 try{
  await db.exec(source('tests/sql/auth-fixture'));
  for(const file of ['c2-identity','c2-fk-indexes','c3-group-directory-candidate','c3-group-intake-candidate',
      'd1-data-intake-candidate','d1-data-processing-candidate','d1-received-pages','d1-applicant-pages','d1-receipt-lookup']){
   await db.exec(source('docs/sql/'+file));
  }
  const regression=source('tests/sql/receipt-lookup-regression');
  await db.exec(regression);
  const boundary=regression.indexOf('do $$begin');
  assert.ok(boundary>0);
  await db.exec(regression.slice(0,boundary)+'commit;');
  await db.query('update tw_identity.data_submissions set metadata_values=$1::jsonb where id=$2',
    [JSON.stringify({'40000000-0000-4000-8000-000000000001':321}),submission]);
  const verify=token=>{
   const actor=actors.get(token);
   if(!actor)throw new ApiError(401,'SIGN_IN_REQUIRED');
   return actor;
  };
  const gateway={verify,async rpc(name,token,input){
   const actor=verify(token),keys=calls.get(name);
   assert.ok(keys,'Unexpected RPC');
   assert.deepEqual(Object.keys(input).sort(),[...keys].sort());
   try{
    return await db.transaction(async tx=>{
     await tx.exec('set local role authenticated');
     await tx.query("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:actor,session_id:'1'+actor.slice(1)})]);
     const args=keys.map((_,index)=>'$'+(index+1)).join(',');
     const result=await tx.query('select public.'+name+'('+args+') as result',keys.map(key=>input[key]));
     return result.rows[0].result;
    });
   }catch(error){
    if(error.code==='42501')throw new ApiError(403,'ACCESS_DENIED');
    throw error;
   }
  }};
  const config={groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,
    dataProcessingEnabled:true,applicantPagesEnabled:true,receivedPagesEnabled:true,receiptLookupEnabled:true};
  server=createApp(config,async()=>{throw Error('External request');},undefined,undefined,{gateway});
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const origin='http://127.0.0.1:'+server.address().port;
  config.allowedOrigin=origin;
  const revoke=()=>db.query('delete from tw_identity.group_grants where principal_id=$1',[actors.get(staff)]);
  return {origin,org,group,submission,receipt,applicant,staff,revoke,close};
 }catch(error){await close();throw error;}
}

if(import.meta.main){
 const f=await receiptFixture();
 try{
  async function lookup(token,scope){
   const response=await fetch(f.origin+'/api/v1/'+(scope?'organizations/'+org+'/':'')+'data-receipt-lookup',{
    method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json',Origin:f.origin},
    body:JSON.stringify({receiptId:receipt})
   });
   assert.equal(response.status,200);
   return (await response.json()).match;
  }
  for(const token of [staff,applicant]){
   assert.deepEqual(await lookup(token,token===staff),{organizationId:org,groupId:group,submissionId:submission,receiptId:receipt});
   assert.equal(await lookup(token,token!==staff),null);
  }
  await f.revoke();
  assert.equal(await lookup(staff,true),null);
  assert.equal((await lookup(applicant,false)).submissionId,submission);
  console.log('PASS authorized receipt, scope separation and revoked staff grant');
 }finally{await f.close();}
}
