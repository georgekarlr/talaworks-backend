// Closed signed inspection through disposable PostgreSQL and a list-only provider fixture.
import assert from 'node:assert/strict';
import {randomBytes,randomUUID} from 'node:crypto';
import {createOutputInspection} from '../src/storage/output-inspection.ts';
import {createUserRecoveryInspection} from '../src/storage/user-recovery-inspection.ts';

async function install({db,section,sql,one,query,read},{baselineOnly=false}={}){
 const history='hosted-canonical-retention-inspection-13d10k';
 const signed='hosted-user-recovery-inspection-13d21c';
 await db.exec([
  read('../tests/output-inspection-fixture.sql'),
  section(history,'CREATE TABLE tw_identity.storage_recovery_jobs_v2','REVOKE ALL ON tw_identity.storage_recovery_jobs_v2'),
  section(history,'CREATE FUNCTION tw_identity.storage_inspection_immutable_v2','REVOKE ALL ON FUNCTION tw_identity.storage_inspection_immutable_v2'),
  section(history,'CREATE TRIGGER storage_inspection_immutable_v2','GRANT USAGE ON SCHEMA tw_identity,tw_attachment_http_private'),
  section('hosted-user-storage-proof-13d16a','CREATE TABLE tw_attachment_http_private.user_storage_proof_key','REVOKE ALL ON TABLE tw_attachment_http_private.user_storage_proof_key'),
  section(signed,'CREATE OR REPLACE FUNCTION tw_attachment_http_private.authorize_user_storage_call','REVOKE ALL ON FUNCTION tw_attachment_http_private.user_inspection_job_v4'),
  `revoke all on all functions in schema tw_attachment_http_private from public;
   revoke all on function public.tw_user_recovery_open_v4(text,text),public.tw_user_recovery_observe_v4(text,text) from public;`
 ].join('\n'));
 if(baselineOnly)return;
 const candidate=sql('d2-output-inspection-candidate');
 await assert.rejects(db.exec(candidate),/Inactive output inspection/);
 await db.exec('rollback;update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false,staff_output_transfers_enabled=false');
 await db.exec(candidate);
 assert.equal(await one(`select count(*)::int v from pg_proc p where p.pronamespace='tw_identity'::regnamespace
  and p.proname like '%output_inspection%v4' and not exists(select from pg_roles r
  where r.rolname in ('anon','authenticated','authenticator','service_role','tw_attachment_service','tw_attachment_cleanup')
   and (has_function_privilege(r.oid,p.oid,'execute') or has_table_privilege(r.oid,'tw_identity.output_inspection_requests_v4','select,insert,update,delete')))`),5);
 return grantInspectionFixture({db,query});
}

export async function grantInspectionFixture({db,query}){
 const key=randomBytes(32);
 await query('insert into tw_attachment_http_private.user_storage_proof_key values(true,$1)',[key]);
 await db.exec(`grant execute on function tw_identity.request_output_inspection_v4(uuid,integer,boolean),
  tw_identity.approve_output_inspection_v4(uuid,uuid,integer,boolean),tw_identity.output_inspection_status_v4(uuid),
  public.tw_user_recovery_open_v4(text,text),public.tw_user_recovery_observe_v4(text,text) to authenticated;
  update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true,staff_output_transfers_enabled=true`);
 console.log('PASS private inspection installation and default role isolation');
 return key;
}

async function pending({one,query,sql},start,action='part'){
 const f=await start(),manager=randomUUID(),sessionId=randomUUID();
 const {reservationId:id}=await f.replace(),c=await f.upload.claim(id,2,action==='put'?'single':'multipart');
 if(action==='put'){
  const operation=randomUUID(),intent='c'.repeat(64);
  await query("select tw_identity.storage_spend_v2($1,$2,1,'put',$3,null,null,null,null)",[c.attemptId,operation,intent]);
  await query("select tw_identity.storage_mark_unknown_v2($1,$2,$3)",[c.attemptId,operation,intent]);
 }else await f.upload.write(c,'version2',{interrupt:action});
 await query('insert into tw_identity.principals(id) values($1)',[manager]);
 await query("insert into public.staff values($1,$2,$3,'Manager')",[f.org,f.group,manager]);
 await query("insert into tw_identity.memberships values($1,$2,'active')",[f.org,manager]);
 async function as(actor,run,session=sessionId){
  const claims={role:'authenticated',aud:'authenticated',is_anonymous:false,sub:actor,session_id:session,
   iss:sql('hosted-user-recovery-inspection-13d21c').match(/'iss' IS DISTINCT FROM '([^']+)'/)[1]};
  await query("select set_config('request.jwt.claims',$1,false)",[JSON.stringify(claims)]);
  return f.asUser(actor,run);
 }
 const request=(actor=manager,res=id,rev=2)=>as(actor,()=>one('select tw_identity.request_output_inspection_v4($1,$2,true) v',[res,rev]));
 const approveInspection=(job,actor=f.approver,res=id)=>as(actor,()=>one('select tw_identity.approve_output_inspection_v4($1,$2,2,true) v',[job,res]));
 const load=(job,session=sessionId)=>as(manager,()=>one('select tw_identity.output_inspection_status_v4($1) v',[job]),session);
 const status=async(...args)=>(await load(...args)).status;
 return {...f,id,c,action,manager,sessionId,request,approveInspection,status,load,as,held:await f.charge()};
}

async function checkAccess(ctx,start){
 const f=await pending(ctx,start);
 for(const actor of [f.author,f.applicant,f.approver])await assert.rejects(f.request(actor),/Inspection access denied|Inspection target unavailable/);
 await assert.rejects(f.request(f.manager,f.original),/target unavailable/);
 await assert.rejects(f.request(f.manager,f.id,1),/target unavailable/);
 const job=await f.request();
 assert.equal(await f.request(),job);
 assert.equal(await f.status(job),'requested');
 await assert.rejects(f.status(job,randomUUID()),/access denied/);
 await assert.rejects(f.approveInspection(job,f.manager),/Independent owner/);
 await assert.rejects(f.approveInspection(job,f.approver,f.original),/Independent owner/);
 assert.equal(await f.approveInspection(job),job);
 assert.equal(await f.approveInspection(job),job);
 assert.equal(await f.status(job),'approved');
 assert.equal(await f.charge(),f.held);
 console.log('PASS current manager session, independent owner and exact inspection target');
}

function inventory(f,scenario){
 const {accountId,bucketId,prefix,destinationId}=f.config,namePrefix=prefix+destinationId+'/';
 const {c,action}=f,fileId=scenario==='wrong version'?'other':'version2';
 const fileName=namePrefix+c.objectId,calls=[];
 const done=action==='finish'||action==='put';
 const row={accountId,bucketId,fileName,fileId,action:done?'upload':'start',
  contentLength:done?c.expectedBytes:0,contentType:'application/octet-stream',
  contentSha1:action==='put'?'a'.repeat(40):'none',
  fileInfo:{tw_session_id:c.attemptId,tw_sha256:c.expectedSha256}};
 const capabilities=['listFiles','listBuckets'];
 if(scenario==='mutating key')capabilities.push('writeFiles');
 const http=async(url,init)=>{
  const op=new URL(url).pathname.split('/').at(-1);
  calls.push(op);
  const body=init.body&&JSON.parse(init.body);
  switch(op){
   case 'b2_authorize_account':return Response.json({accountId,authorizationToken:'fixture',apiInfo:{storageApi:{
    apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',
    allowed:{buckets:[{id:bucketId}],namePrefix,capabilities}}}});
   case 'b2_list_buckets':return Response.json({buckets:[{bucketId,bucketType:'allPrivate'}]});
   case 'b2_list_unfinished_large_files':
    assert.equal(body.namePrefix,fileName);
    return Response.json({files:done||scenario==='missing'?[]:[row],nextFileId:scenario==='partial'?'more':null});
   case 'b2_list_file_versions':
    assert.equal(body.prefix,fileName);
    return Response.json({files:done?[row]:[],nextFileId:null,nextFileName:null});
   case 'b2_list_parts':
    assert.deepEqual(body,{fileId,startPartNumber:2,maxPartCount:1});
    return Response.json({parts:[{fileId,partNumber:2,contentLength:c.expectedBytes-c.partBytes,
     contentSha1:(scenario==='wrong digest'?'3':'2').repeat(40)}],nextPartNumber:null});
   default:throw Error('Unexpected provider request');
  }
 };
 return {http,calls};
}

function inspector(ctx,f,key,scenario='normal'){
 const provider=inventory(f,scenario),steps=[];
 const actor={principalId:f.manager,sessionId:f.sessionId};
 const rpcHttp=async(url,init)=>{
  const name=new URL(url).pathname.split('/').at(-1);
  assert.ok(['tw_user_recovery_open_v4','tw_user_recovery_observe_v4'].includes(name));
  const {p_envelope,p_signature}=JSON.parse(init.body);
  steps.push(name);
  const observing=name==='tw_user_recovery_observe_v4';
  if(observing&&scenario==='revoked')await ctx.query("update tw_identity.memberships set status='inactive' where principal_id=$1",[f.manager]);
  const result=await f.as(f.manager,()=>ctx.one('select public.'+name+'($1,$2) v',[p_envelope,p_signature]));
  if((observing&&scenario==='lost reply')||(!observing&&scenario==='lost open'))throw Error('Simulated reply loss');
  return Response.json(result);
 };
 const run=createUserRecoveryInspection({url:'https://fixture.supabase.co',publishableKey:'sb_publishable_fixture',
  proofKey:key,mode:'talaworks_managed',destination:{...f.config,keyId:'inspection-only'},
  verify:async()=>actor,rpcHttp,providerHttp:provider.http});
 const inspect=(job,signal)=>run(job,'fixture.mock.token',signal);
 const recover=createOutputInspection({load:job=>f.load(job),inspect});
 return {run:job=>inspect(job,new AbortController().signal),recover:job=>recover(job,new AbortController().signal),steps,calls:provider.calls};
}

async function retained(ctx,f,job,observed){
 const state=await ctx.one(`select jsonb_build_object('frozen',a.recovery_frozen_at is not null,
  'held',a.cleaned_at is null and a.published_at is null and r.released_at is null and r.committed_at is null,
  'original',o.committed_at is not null and o.cleanup_key is null and o.released_at is null,
  'uncertain',x.state='unknown' and x.result_digest is null,
  'evidence',j.completed_at is not null and j.evidence->>'kind'='positive-observation'
    and j.evidence->>'operationId'=x.operation_id::text and j.evidence->>'intentDigest'=x.intent_digest
    and j.evidence->>'providerId'='version2' and length(j.evidence->>'evidenceDigest')=64)
  v from tw_identity.storage_recovery_jobs_v2 j join tw_identity.storage_attempts_v2 a using(attempt_id)
  join tw_identity.storage_dispatch_v2 x on x.operation_id=j.operation_id and x.attempt_id=a.attempt_id
  join tw_identity.approval_output_reservations r on r.id=a.output_reservation_id
  join tw_identity.approval_output_reservations o on o.id=r.replaces_id where j.job_id=$1`,[job]);
 assert.deepEqual(state,{frozen:true,held:true,original:true,uncertain:true,evidence:observed});
 assert.equal(await f.charge(),f.held);
 assert.equal((await f.page()).summary.revision,2);
 await ctx.act(f.approver);
 await assert.rejects(f.approve(2),/not ready/);
 await ctx.act(f.author);
}

async function checkEvidence(ctx,start,key){
 for(const action of ['put','start','part','finish']){
  const f=await pending(ctx,start,action),job=await f.approveInspection(await f.request());
  const client=inspector(ctx,f,key);
  assert.deepEqual(await client.run(job),{status:'observed-held'});
  assert.deepEqual(client.steps,['tw_user_recovery_open_v4','tw_user_recovery_observe_v4']);
  assert.equal(await f.status(job),'observed-held');
  const calls=[...client.calls];
  assert.equal(calls.length,action==='part'?5:4);
  await assert.rejects(client.run(job),/IDENTITY_UNAVAILABLE/);
  assert.deepEqual(client.calls,calls);
  await retained(ctx,f,job,true);
  console.log('PASS signed list-only inspection records evidence once, preserving unknown dispatch and both charges',action);
 }
}

async function checkUncertain(ctx,start,key){
 for(const scenario of ['missing','partial','wrong digest','wrong version','mutating key','revoked','lost open','lost reply']){
  const f=await pending(ctx,start),job=await f.approveInspection(await f.request());
  const client=inspector(ctx,f,key,scenario);
  if(scenario==='revoked')await assert.rejects(client.recover(job),/OUTPUT_INSPECTION_UNCONFIRMED/);
  else assert.deepEqual(await client.recover(job),{status:scenario==='lost reply'?'observed-held':'opened-held'});
  const recorded=scenario==='lost reply';
  if(scenario==='revoked'){
   await assert.rejects(f.status(job),/target unavailable/);
   await ctx.query("update tw_identity.memberships set status='active' where principal_id=$1",[f.manager]);
  }
  assert.equal(await f.status(job),recorded?'observed-held':'opened-held');
  assert.equal(client.steps.length,recorded||scenario==='revoked'?2:1);
  const calls=[...client.calls];
  await assert.rejects(client.run(job),/IDENTITY_UNAVAILABLE/);
  assert.deepEqual(client.calls,calls);
  const restart=inspector(ctx,f,key);
  assert.deepEqual(await restart.recover(job),{status:recorded?'observed-held':'opened-held'});
  assert.deepEqual(restart.steps,[]);
  assert.deepEqual(restart.calls,[]);
  await retained(ctx,f,job,recorded);
  console.log('PASS uncertain response holds original, replacement and one-use inspection',scenario);
 }
}

async function checkDrift(ctx,start,key){
 const f=await pending(ctx,start),job=await f.approveInspection(await f.request());
 await ctx.query("update tw_identity.memberships set status='inactive' where principal_id=$1",[f.approver]);
 const client=inspector(ctx,f,key);
 await assert.rejects(client.run(job),/IDENTITY_UNAVAILABLE/);
 await ctx.query("update tw_identity.memberships set status='active' where principal_id=$1",[f.approver]);
 await ctx.query('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false');
 try{await assert.rejects(client.run(job),/IDENTITY_UNAVAILABLE/);}
 finally{await ctx.query('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true');}
 assert.equal(await f.status(job),'approved');
 assert.equal(await ctx.one('select recovery_frozen_at is null v from tw_identity.storage_attempts_v2 where attempt_id=$1',[f.c.attemptId]),true);
 assert.deepEqual(client.calls,[]);
 assert.equal(await f.charge(),f.held);
 console.log('PASS revoked owner and disabled inspection prevent provider calls and roll back the freeze');
}

async function raceApproval(ctx,start){
 const f=await pending(ctx,start),job=await f.request();
 const {winner,result}=await ctx.overlap(ctx.db,f.approver,()=>f.approveInspection(job),async peer=>{
  await peer.query('set session authorization authenticator;set role authenticated');
  try{return await ctx.one('select tw_identity.approve_output_inspection_v4($1,$2,2,true) v',[job,f.id],peer);}
  finally{await peer.query('reset role;reset session authorization');}
 });
 assert.ifError(result.error);
 assert.equal(result.value,winner);
 assert.equal(await ctx.one('select count(*)::int v from tw_identity.storage_recovery_jobs_v2 where attempt_id=$1',[f.c.attemptId]),1);
 assert.equal(await f.status(job),'approved');
 console.log('PASS concurrent owner confirmations share one inspection job');
}

export async function checkOutputInspection(ctx,start){
 const key=await install(ctx);
 await checkAccess(ctx,start);
 await raceApproval(ctx,start);
 await checkDrift(ctx,start,key);
 await checkEvidence(ctx,start,key);
 await checkUncertain(ctx,start,key);
}

export {install, pending, inspector};
