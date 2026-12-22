// Loaded only by the disposable PostgreSQL rehearsal. No live provider transport.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';
import {createExactVersionRemoval} from '../src/storage/exact-version-removal.ts';
import {checkOutputMultipart} from './check-output-multipart.mjs';
import {checkOutputRenewal} from './check-output-renewal.mjs';
import {checkOutputRecovery} from './check-output-recovery.mjs';
import {createRemovalFinalization} from '../src/storage/removal-finalization.ts';

async function install({db,section,read,sql,one},{baselineOnly=false}={}){
 const ledger='hosted-canonical-ledger-13d10g',removal='hosted-closed-removal-authorization-13d20e';
 const atomic='hosted-atomic-removal-finalization-13d20f';
 await db.exec([
  read('../tests/output-cleanup-fixture.sql'),
  section(ledger,'create table tw_identity.storage_attempts_v2 (','CREATE ROLE tw_storage_v2_registry_owner'),
  section('review-storage-identifier-compatibility-phase-49d8','ALTER TABLE tw_identity.storage_attempts_v2 DROP CONSTRAINT storage_attempts_v2_generation_check','-- CREATE OR REPLACE preserves'),
  section(ledger,'CREATE FUNCTION tw_identity.storage_deny_history_change_v2','CREATE TRIGGER storage_registry_immutable_v2'),
  section(ledger,'CREATE TRIGGER storage_history_no_truncate_1_v2','CREATE FUNCTION tw_identity.storage_guard_attempt_v2'),
  section(ledger,'CREATE FUNCTION tw_identity.storage_guard_dispatch_v2','REVOKE ALL ON TABLE tw_identity.storage_attempts_v2'),
  section(removal,'CREATE TABLE tw_identity.storage_removal_jobs_v3','REVOKE ALL ON TABLE tw_identity.storage_removal_jobs_v3'),
  section(removal,'CREATE FUNCTION tw_identity.guard_storage_removal_job_v3','CREATE TRIGGER removal_no_truncate_v3'),
  section(atomic,'CREATE FUNCTION tw_identity.removal_observation_digest_v3','REVOKE ALL ON FUNCTION tw_identity.removal_observation_digest_v3'),
  section(atomic,'CREATE OR REPLACE FUNCTION tw_identity.storage_guard_attempt_v2','CREATE OR REPLACE FUNCTION tw_identity.storage_retain_attempt_charge_v2'),
  section('hosted-canonical-operations-13d10h','create function tw_identity.storage_lock_budget_v2','create function tw_identity.storage_check_budget_v2'),
  'insert into tw_identity.storage_attempt_budget_v2 values(true,10,100000);',
  section(ledger,'CREATE TRIGGER storage_guard_attempt_v2','CREATE FUNCTION tw_identity.storage_guard_dispatch_v2'),
  section(atomic,'CREATE OR REPLACE FUNCTION tw_identity.removal_target_v3','-- Preserve the existing signature'),
  section('hosted-canonical-retention-inspection-13d10k','CREATE TRIGGER storage_retain_applicant_charge_v2','CREATE TRIGGER storage_retain_output_charge_v2'),
  sql('review-removal-replay-alias-phase-49d11')
 ].join('\n'));
 if(baselineOnly)return;
 const candidate=sql('d2-output-cleanup-candidate');
 await assert.rejects(db.exec(candidate),/Inactive output cleanup/);
 await db.exec('rollback;update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false,staff_output_transfers_enabled=false');
 await db.exec(candidate);
 const recovery=sql('d2-output-recovery-candidate');
 await db.exec('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true');
 await assert.rejects(db.exec(recovery),/Inactive output recovery/);
 await db.exec('rollback;update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false');
 await db.exec(recovery);
 const renewal=sql('d2-output-renewal-candidate');
 await db.exec('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true');
 await assert.rejects(db.exec(renewal),/Inactive renewal/);
 await db.exec('rollback;update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false');
 await db.exec(renewal);
 assert.equal(await one(`select count(*)::int v from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='tw_identity' and p.proname like '%_v4'
   and not exists(select from pg_roles r where r.rolname in ('anon','authenticated','service_role','authenticator','tw_attachment_service','tw_attachment_cleanup')
   and has_function_privilege(r.oid,p.oid,'execute'))`),24);
 return grantCleanupFixture({db});
}

export async function grantCleanupFixture({db}){
 // Only the disposable fixture exposes these functions for role checks.
 await db.exec(`grant execute on function tw_identity.cancel_unused_replacement_v4(uuid,uuid,uuid,integer,boolean),
  tw_identity.request_output_cleanup_v4(uuid,uuid,integer,boolean),
  tw_identity.approve_output_cleanup_v4(uuid,boolean),tw_identity.review_output_renewal_v4(uuid),
  tw_identity.renew_output_cleanup_v4(uuid,uuid,integer,uuid,uuid,boolean) to authenticated;
  update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true,staff_output_transfers_enabled=true`);
 console.log('PASS cleanup disabled staging and private ACL');
}

const mode='talaworks_managed';
function simulatedProvider(f,scenario='exact'){
 const {bucketId,accountId,destinationId,prefix}=f.config;
 const namePrefix=prefix+destinationId+'/',fileName=namePrefix+f.initial.objectId;
 const fileId='version1';
 const calls={deletes:0,lists:0};
 const http=async(url,init)=>{
  const method=new URL(url).pathname.split('/').at(-1);
  switch(method){
   case 'b2_authorize_account':return Response.json({accountId,authorizationToken:'fixture',
    apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',
     allowed:{buckets:[{id:bucketId}],namePrefix,capabilities:['listFiles','deleteFiles','listBuckets']}}}});
   case 'b2_list_buckets':return Response.json({buckets:[{bucketId,bucketType:'allPrivate'}]});
   case 'b2_list_file_versions':{
    calls.lists++;
    assert.equal(JSON.parse(init.body).prefix,fileName);
    const present=!calls.deletes||scenario==='still present';
    const file={bucketId,accountId,fileName,fileId:scenario==='wrong generation'?'other':fileId,action:'upload',contentLength:f.initial.expectedBytes};
    return Response.json({files:present?[file]:[],nextFileId:null,nextFileName:null});
   }
   case 'b2_list_unfinished_large_files':return Response.json({files:[],nextFileId:null});
   case 'b2_delete_file_version':
    assert.deepEqual(JSON.parse(init.body),{fileId,fileName});
    calls.deletes++;
    if(scenario==='lost reply')throw Error('Simulated disconnect');
    return Response.json({fileId,fileName});
   default:throw Error('Unexpected fixture call');
  }
 };
 return {calls,http,remove:createExactVersionRemoval(f.config,mode,http)};
}

function providerConfig(destinationId){
 return {accountId:'fixture',bucketId:'private',prefix:'review/',destinationId,
  keyId:'fixture',applicationKey:'synthetic-provider-only'};
}
async function setup(ctx,{unconfirmed=false,publishInitial,sizes,seedOriginal}={}){
 const {db,query,one,fixture,act}=ctx;
 async function bind({destination}){
  const fingerprint=destinationFingerprint(mode,providerConfig(destination));
  await query('insert into public.bindings values($1,$2)',[destination,fingerprint]);
  return {destinationId:destination,mode,fingerprint};
 }
 const f=await fixture({...sizes,publishInitial:publishInitial&&
  (async scope=>publishInitial(scope,await bind(scope)))});
 const config=providerConfig(f.destination);
 const fingerprint=destinationFingerprint(mode,config);
 if(!publishInitial)await bind(f);
 await query("insert into tw_identity.memberships values($1,$2,'active')",[f.org,f.approver]);
 await query('update tw_identity.organizations set owner_id=$2 where id=$1',[f.org,f.approver]);
 async function seedAttempt(id,partBytes=null,partCount=null){
  await query(`insert into tw_identity.storage_attempts_v2(attempt_id,output_reservation_id,output_draft_id,
   submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,
   case_revision,expected_bytes,expected_sha256,expected_mime,transfer_kind,part_bytes,part_count,expires_at)
   select r.attempt_id,r.id,r.draft_id,d.submission_id,d.author_id,gen_random_uuid(),r.destination_id,$2,$3,
   r.object_id,r.slot_id,r.claim_revision,d.case_revision,r.expected_bytes,r.expected_sha256,r.expected_mime,
   case when $4::bigint is null then 'single' else 'multipart' end,$4,$5,r.expires_at from tw_identity.approval_output_reservations r
   join tw_identity.approval_output_drafts d on d.id=r.draft_id where r.id=$1`,[id,fingerprint,mode,partBytes,partCount]);
 }
 async function publish(id,receipt,ack){
  await seedAttempt(id);
  await query(`insert into tw_identity.storage_dispatch_v2(operation_id,attempt_id,sequence,action,intent_digest)
   select gen_random_uuid(),attempt_id,1,'put',repeat('c',64) from tw_identity.approval_output_reservations where id=$1`,[id]);
  if(ack)await query(`update tw_identity.storage_dispatch_v2 set state='acknowledged',observed_at=clock_timestamp(),
   result_digest=repeat('d',64) where attempt_id=(select attempt_id from tw_identity.approval_output_reservations where id=$1)`,[id]);
  await query(`update tw_identity.storage_attempts_v2 a set phase='stored',generation=r.generation,
   published_at=clock_timestamp(),publication_receipt=$2 from tw_identity.approval_output_reservations r
   where r.id=$1 and a.output_reservation_id=r.id`,[id,JSON.stringify(receipt)]);
 }
 if(seedOriginal)await seedOriginal(f,seedAttempt);
 else if(!publishInitial)await publish(f.original,f.previous,!unconfirmed);
 const asUser=async(actor,run)=>{
  await act(actor);
  await db.exec('set session authorization authenticator;set role authenticated');
  try{return await run();}finally{await db.exec('reset role;reset session authorization');await act(f.author);}
 };
 const request=(actor,rev=3,confirmed=true)=>asUser(actor,()=>one('select tw_identity.request_output_cleanup_v4($1,$2,$3,$4) v',
  [f.submission,f.original,rev,confirmed]));
 const approveJob=(actor,job)=>asUser(actor,()=>one('select tw_identity.approve_output_cleanup_v4($1,true) v',[job]));
 const spend=(job,ref='fixture-writer',session=db)=>one('select tw_identity.spend_output_cleanup_v4($1,$2) v',[job,ref],session);
 const record=(job,dispatch,digest,observed,session=db)=>session.query('select tw_identity.record_output_cleanup_v4($1,$2,$3,$4)',[job,dispatch,digest,observed]);
 const state=job=>one('select state v from tw_identity.storage_removal_jobs_v3 where job_id=$1',[job]);
 const replace=async()=>{
  const r=await f.replace(),c=await f.claim(r.reservationId,2);
  await query("select tw_identity.record_output_stored($1,$2,$3,'version2')",[c.reservationId,c.attemptId,c.objectId]);
  const receipt=await one("select tw_identity.service_commit_verified_output($1,$2,$3,$4,2,$5,'version2',$6,$7,$8) v",
   [f.submission,f.draft,c.reservationId,c.attemptId,c.objectId,c.expectedBytes,c.expectedSha256,c.expectedMime]);
  await publish(r.reservationId,receipt,true);
  return receipt;
 };
 return {...f,config,asUser,request,approveJob,spend,record,state,swap:replace};
}

async function checkAuthorization(ctx){
 const {query,act}=ctx;
 const uncertain=await setup(ctx,{unconfirmed:true});
 await assert.rejects(uncertain.swap(),/cleanup path unavailable/);
 assert.equal(await uncertain.charge(),50);
 const f=await setup(ctx);
 await assert.rejects(f.request(f.author,2),/Retired output revision/);
 await f.swap();
 await assert.rejects(f.cleanup(),/capacity retained/);
 await assert.rejects(f.request(f.author,2),/Retired output revision/);
 await assert.rejects(f.request(f.applicant),/Author confirmation/);
 await assert.rejects(f.request(f.author,3,false),/Author confirmation/);
 const job=await f.request(f.author);
 await assert.rejects(f.approveJob(f.author,job),/Independent owner/);
 await assert.rejects(f.approveJob(f.applicant,job),/Independent owner/);
 await assert.rejects(f.spend(job),/job conflict/);
 await f.approveJob(f.approver,job);
 await query("update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false");
 await assert.rejects(f.spend(job),/Independent owner/);
 await query("update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true");
 await query("delete from public.staff where org_id=$1 and actor_id=$2",[f.org,f.author]);
 await assert.rejects(f.spend(job),/Independent owner/);
 await query("insert into public.staff values($1,$2,$3,'Processor')",[f.org,f.group,f.author]);
 await assert.rejects(f.spend(job,''),/administrator required/);
 await query("update tw_identity.memberships set status='inactive' where org_id=$1",[f.org]);
 await assert.rejects(f.spend(job),/Independent owner/);
 await query("update tw_identity.memberships set status='active' where org_id=$1",[f.org]);
 await query("update public.bindings set fingerprint=repeat('0',64) where destination=$1",[f.destination]);
 await assert.rejects(f.spend(job),/target unavailable/);
 assert.equal(await f.state(job),'approved');
 assert.equal(await f.charge(),100);
 await act(f.approver);
 await assert.rejects(f.approve(3),/not ready/);
 console.log('PASS confirmed retirement, dispatch evidence, independent owner, revocation and binding drift');
}

async function approved(ctx){
 const f=await setup(ctx);
 const receipt=await f.swap();
 const job=await f.request(f.author);
 await f.approveJob(f.approver,job);
 return {...f,job,receipt};
}

async function checkUncertainty(ctx){
 for(const scenario of ['wrong generation','lost reply','still present']){
  const f=await approved(ctx);
  const {calls,remove}=simulatedProvider(f,scenario);
  let dispatch;
  const finish=createRemovalFinalization({spend:f.spend,remove,record:(job,id,digest,ok)=>{
   dispatch=id;
   return f.record(job,id,digest,ok);
  }});
  assert.deepEqual(await finish(f.job,'fixture-writer',new AbortController().signal),{status:'unknown'});
  assert.equal(calls.deletes,scenario==='wrong generation'?0:1);
  assert.equal(await f.state(f.job),'unknown');
  await f.record(f.job,dispatch,null,false);
  await assert.rejects(f.record(f.job,dispatch,'a'.repeat(64),true),/observation conflict/);
  await assert.rejects(f.spend(f.job),/job conflict/);
  assert.equal(await f.charge(),100);
  assert.equal((await f.page()).summary.revision,3);
 }
 console.log('PASS wrong generation, lost acknowledgment and remaining version retain charges without retry');
}

async function checkFinalization(ctx){
 const {act,db,query,one}=ctx;
 const f=await approved(ctx);
 const {calls,remove}=simulatedProvider(f);
 let evidence;
 const finish=createRemovalFinalization({spend:f.spend,remove,record:async(...args)=>{
  evidence=args;
  await f.record(...args);
  throw Error('Simulated lost database acknowledgment');
 }});
 await assert.rejects(finish(f.job,'fixture-writer',new AbortController().signal),/lost database acknowledgment/);
 assert.deepEqual(calls,{deletes:1,lists:2});
 assert.equal(await f.state(f.job),'observed');
 await f.record(...evidence);
 assert.equal(await f.charge(),60);
 assert.equal((await f.page()).summary.revision,4);
 assert.equal(await one("select count(*)::int v from tw_identity.audit where target_id=$1 and event='output_cleanup_completed'",[f.submission]),1);
 await act(f.approver);
 assert.equal((await f.page()).summary.canReviewRelease,true);
 await f.approve(4);
 await f.record(...evidence);
 await act(f.applicant);
 assert.deepEqual((await f.list()).items.map(x=>x.attachmentId),[f.receipt.attachmentId]);
 assert.equal(await f.charge(),60);
 assert.equal(await one('select count(*)::int v from tw_identity.storage_attempts_v2 where submission_id=$1 and cleaned_at is null',[f.submission]),1);
 console.log('PASS one provider deletion, lost database reply, safe receipt replay and replacement-only release');

 const g=await approved(ctx);
 const target=await g.spend(g.job);
 const proof=await simulatedProvider(g).remove(target,new AbortController().signal);
 assert.equal(proof.status,'observed');
 await assert.rejects(g.record(g.job,randomUUID(),proof.digest,true),/dispatch mismatch/);
 await assert.rejects(g.record(g.job,target.dispatchId,'0'.repeat(64),true),/evidence mismatch/);
 await assert.rejects(query('update tw_identity.storage_attempts_v2 set cleaned_at=now(),recovery_frozen_at=now() where attempt_id=$1',[target.attemptId]),/history immutable/);
 await assert.rejects(g.cleanup(),/capacity retained/);
 await db.exec(`create function public.reject_finalize() returns trigger language plpgsql as $$
  begin
   if exists(select from tw_identity.approval_output_reservations r join tw_identity.storage_attempts_v2 a
     on a.output_reservation_id=r.id join tw_identity.storage_removal_jobs_v3 j on j.job_id=r.cleanup_key
     where r.draft_id=new.id and r.released_at=a.cleaned_at and a.cleaned_at=j.observed_at)
   then raise exception 'Injected after charge release';end if;
   raise exception 'Expected released evidence missing';
  end $$;
  create trigger abort_finalization before update on tw_identity.approval_output_drafts for each row execute function public.reject_finalize();`);
 await assert.rejects(g.record(g.job,target.dispatchId,proof.digest,true),/Injected after charge release/);
 await db.exec('drop trigger abort_finalization on tw_identity.approval_output_drafts;drop function public.reject_finalize()');
 assert.equal(await g.charge(),100);
 assert.equal(await g.state(g.job),'spent');
 assert.equal((await g.page()).summary.revision,3);
 assert.equal(await one('select cleaned_at v from tw_identity.storage_attempts_v2 where attempt_id=$1',[target.attemptId]),null);
 // Authorization loss stops a new spend but cannot erase evidence of an
 // already spent operation.
 await query("update tw_identity.memberships set status='inactive' where org_id=$1",[g.org]);
 await g.record(g.job,target.dispatchId,proof.digest,true);
 assert.equal(await g.charge(),60);
 console.log('PASS evidence mismatch, direct release denial and full rollback on late error');
}

async function checkRaces(ctx){
 const f=await approved(ctx);
 const {winner,result}=await ctx.overlap(ctx.db,f.author,()=>f.spend(f.job),peer=>f.spend(f.job,'second',peer));
 assert.equal(result.error?.code,'40001');
 assert.equal(await f.state(f.job),'spent');
 const provider=simulatedProvider(f);
 const proof=await provider.remove(winner,new AbortController().signal);
 assert.equal(proof.status,'observed');
 const commit=session=>f.record(f.job,winner.dispatchId,proof.digest,true,session);
 const raced=await ctx.overlap(ctx.db,f.author,()=>commit(),peer=>commit(peer));
 assert.ifError(raced.result.error);
 assert.equal((await f.page()).summary.revision,4);
 assert.equal(await f.charge(),60);
 assert.equal(provider.calls.deletes,1);
 console.log('PASS competing dispatches and overlapping evidence confirmations settle once');
}

export async function checkOutputCleanup(ctx){
 await install(ctx);
 await checkApplicant(ctx);
 await checkAuthorization(ctx);
 await checkUncertainty(ctx);
 await checkFinalization(ctx);
 await checkRaces(ctx);
 await checkOutputRecovery(ctx,approved,simulatedProvider);
 await checkOutputRenewal(ctx,setup,simulatedProvider);
 await checkOutputMultipart(ctx,setup,simulatedProvider);
}

// Model an already authorized applicant spend to verify the existing v3
// guard, release and acknowledgment replay after adding the output family.
async function checkApplicant(ctx){
 const {query,one}=ctx;
 const f=await setup(ctx);
 const [id,res,job,attempt,dispatch,object,attachment]=Array.from({length:7},()=>randomUUID());
 await query("insert into tw_identity.data_submissions values($1,$2,$3,$4,3,1,'draft',now())",[id,f.org,f.group,f.applicant]);
 await query(`update tw_identity.attachment_reservations set id=$1,org_id=$2,group_id=$3,applicant_id=$4,
  submission_id=$5,cleanup_requested_at=clock_timestamp(),cleanup_key=$6,object_id=$7,expected_mime='application/pdf',
  expected_sha256=repeat('a',64) where destination_id=$8`,[res,f.org,f.group,f.applicant,id,job,object,f.destination]);
 await query(`insert into tw_identity.storage_attempts_v2(attempt_id,applicant_reservation_id,submission_id,actor_id,
  session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,expected_bytes,expected_sha256,
  expected_mime,transfer_kind,expires_at) values($1,$2,$3,$4,gen_random_uuid(),$5,$6,$7,$8,gen_random_uuid(),1,10,
  repeat('a',64),'application/pdf','single',now()+interval '5 minutes')`,
 [attempt,res,id,f.applicant,f.destination,destinationFingerprint(mode,f.config),mode,object]);
 await query("insert into tw_identity.storage_dispatch_v2(operation_id,attempt_id,sequence,action,intent_digest) values(gen_random_uuid(),$1,1,'put',repeat('a',64))",[attempt]);
 await query("update tw_identity.storage_dispatch_v2 set state='acknowledged',observed_at=clock_timestamp(),result_digest=repeat('a',64) where attempt_id=$1",[attempt]);
 await query(`update tw_identity.storage_attempts_v2 set phase='stored',generation='applicant1',published_at=clock_timestamp(),
  publication_receipt=jsonb_build_object('attachmentId',$2::uuid) where attempt_id=$1`,[attempt,attachment]);
 await query("insert into tw_identity.attachment_transfer_attempts values($1,$2,'committed','applicant1')",[res,attempt]);
 await query('insert into tw_identity.committed_attachments values($1,$2)',[res,attachment]);
 await query(`insert into tw_identity.storage_removal_jobs_v3(job_id,attempt_id,reservation_id,org_id,requester_id,request_revision,
  approved_by,approved_at,approval_expires_at,dispatch_id,spent_at,writer_assurance_ref,state)
  values($1,$2,$3,$4,$5,2,$6,now(),now()+interval '5 minutes',$7,now(),'fixture','spent')`,
 [job,attempt,res,f.org,f.applicant,f.approver,dispatch]);
 const digest=await one(`select tw_identity.removal_observation_digest_v3($1,$2,attempt_id,destination_id,fingerprint,object_id,
  generation,expected_bytes) v from tw_identity.storage_attempts_v2 where attempt_id=$3`,[job,dispatch,attempt]);
 await assert.rejects(f.record(job,dispatch,digest,true),/no rows/);
 await assert.rejects(query("update tw_identity.attachment_reservations set released_at=now(),release_reason='verified_absent' where id=$1",[res]),/capacity retained/);
 const record=()=>query('select tw_identity.record_committed_draft_removal_v3($1,$2,$3,true)',[job,dispatch,digest]);
 await record();
 await record();
 assert.equal(await f.charge(),40);
 assert.equal(await one('select revision v from tw_identity.data_submissions where id=$1',[id]),4);
 assert.equal((await f.page()).summary.revision,2);
 console.log('PASS applicant v3 release and replay remain isolated from staff cleanup');
}

export {install, setup, simulatedProvider};
