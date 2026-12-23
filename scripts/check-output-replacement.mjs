// Synthetic identities and provider evidence in a fresh, disposable PostgreSQL database.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';

const quota=process.argv.includes('--quota');
const checkpoint=process.argv.includes('--checkpoint');
const accounts=checkpoint||process.argv.includes('--accounts');
const maintenance=accounts||process.argv.includes('--maintenance');
const hosted=maintenance||process.argv.includes('--hosted-recovery');
const upgrade=hosted||process.argv.includes('--upgrade');
const pg=upgrade||quota||process.argv.includes('--concurrency')?await import('./output-replacement-postgres.mjs'):null;
function memoryDatabase(){
 const {PGlite}=createRequire(import.meta.url)(process.env.TALAWORKS_TEST_PGLITE||'@electric-sql/pglite');
 return new PGlite();
}
const db=pg?await pg.localPostgres({separateOwner:hosted}):memoryDatabase();
const read=path=>readFileSync(new URL(path,import.meta.url),'utf8');
const sql=name=>read('../docs/sql/'+name+'.sql');
const query=async(text,args=[])=>(await db.query(text,args)).rows;
const one=async(text,args=[],session=db)=>(await session.query(text,args)).rows[0].v;
function section(file,start,stop){
 const body=sql(file),a=body.indexOf(start),b=body.indexOf(stop,a+1);
 assert.ok(a>=0&&b>a,'Missing section '+start);
 return body.slice(a,b);
}
function functions(file,...names){
 const body=sql(file+'-candidate');
 return names.map(name=>{
  const a=body.search(new RegExp('create (or replace )?function tw_identity\\.'+name+'\\('));
  const b=body.indexOf('$$;',a);
  assert.ok(a>=0&&b>a,'Missing function '+name);
  return body.slice(a,b+3);
 }).join('\n');
}

async function install(){
 const staging='d2-output-staging-candidate',release='d2-output-release-candidate';
 await db.exec([
  read('../tests/output-replacement-fixture.sql'),
  section(staging,'create table tw_identity.approval_output_drafts','create or replace function tw_identity.reserve_attachment'),
  section(staging,'create function tw_identity.output_case_context','-- Intentionally no operational grants'),
  section(release,'alter table tw_identity.approval_output_reservations','create function tw_identity.bound_output_cleanup_target'),
  functions('d2-output-release','finish_bound_output_cleanup','output_ready_for_release','approve_and_release_output','guard_output_release_insert','guard_approval_output_decision'),
  'create trigger validate_output_release_insert before insert on tw_identity.approval_output_releases for each row execute function tw_identity.guard_output_release_insert();',
  'create trigger approval_output_release_boundary before insert or update on tw_identity.data_case_workflow for each row execute function tw_identity.guard_approval_output_decision();',
  functions('d1-data-processing','data_case_public_history','data_case_state','data_staff_command'),
  functions('d2-output-command','data_staff_detail'),
  functions('d2-output-visibility','released_output_scope','released_output_rows','released_output_list'),
  functions('d2-staff-output-transfer-service','require_staff_output_transfer','require_output_draft_scope','service_reserve_output_attachment','service_claim_output_attachment','service_commit_verified_output'),
  functions('d2-staff-output-readiness','staff_output_readiness'),
  functions('d2-staff-output-page','staff_output_page'),
  section('hosted-atomic-removal-finalization-13d20f','CREATE OR REPLACE FUNCTION tw_identity.storage_retain_attempt_charge_v2','CREATE OR REPLACE FUNCTION tw_identity.removal_target_v3'),
  section('hosted-canonical-retention-inspection-13d10k','CREATE TRIGGER storage_retain_output_charge_v2','CREATE TABLE tw_identity.storage_recovery_jobs_v2'),
 ].join('\n'));
 if(upgrade)return;
 const candidate=sql('d2-output-replacement-candidate');
 await assert.rejects(db.exec(candidate),/Disable staff transfers/);
 await db.exec('rollback;update tw_identity.data_intake_gate set staff_output_transfers_enabled=false');
 await db.exec(candidate);
 await db.exec('update tw_identity.data_intake_gate set staff_output_transfers_enabled=true');
 const permissions=await query(`select p.proname from pg_proc p join pg_namespace n on p.pronamespace=n.oid
  where n.nspname='tw_identity' and p.proname in ('lock_output_original','reserve_output_change',
   'reserve_output_attachment','reserve_output_replacement','guard_output_replacement')
  and not exists(select from pg_roles r where r.rolname in ('anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup')
   and has_function_privilege(r.oid,p.oid,'execute'))`);
 assert.equal(permissions.length,5);
 console.log('PASS private entry points');
}
const act=id=>one("select set_config('fixture.actor',$1,false) v",[id]);
const mime='application/pdf',hash='a'.repeat(64),newHash='b'.repeat(64);
async function fixture({originalBytes=40,replacementBytes=50,slotBytes=80,publishInitial,enroll}={}){
 const [org,group,applicant,author,approver,submission,slot,other,destination]=Array.from({length:9},()=>randomUUID());
 await query('insert into tw_identity.principals values($1),($2),($3)',[applicant,author,approver]);
 await query('insert into tw_identity.organizations values($1)',[org]);
 await query("insert into tw_identity.groups values($1,$2,'active','Records')",[org,group]);
 await query("insert into public.staff values($1,$2,$3,'Processor'),($1,$2,$4,'Approver')",[org,group,author,approver]);
 await query("insert into tw_identity.intake_rule_versions values($1,$2,1,'[]')",[org,group]);
 await query('insert into tw_identity.attachment_destinations values($1,$2,$3,$4)',[destination,org,group,originalBytes+replacementBytes+10]);
 if(enroll)await enroll({org,group,destination,slot,submission,applicant});
 else await query('insert into tw_identity.attachment_reservations values($1,10,null)',[destination]);
 const slots=[slot,other].map((slotId,i)=>({slotId,label:i?'Supporting letter':'Decision letter',
   minFiles:i?0:1,maxFiles:1,maxBytes:slotBytes,allowedMimeTypes:[mime]}));
 await query("insert into tw_identity.approval_output_rule_versions values($1,$2,1,'required_files',$3,$4)",[org,group,JSON.stringify(slots),destination]);
 await query("insert into tw_identity.data_submissions values($1,$2,$3,$4,7,1,$5,now())",
  [submission,org,group,applicant,enroll?'draft':'submitted']);
 if(enroll)await query("update tw_identity.data_submissions set status='submitted' where id=$1",[submission]);
 await query("insert into tw_identity.data_case_workflow values($1,'in_review',null,null)",[submission]);
 await act(author);
 const draft=(await one('select tw_identity.create_output_draft($1,7) v',[submission])).draftId;
 const page=()=>one(`select tw_identity.staff_output_page($1,7,revision,null,100) v
   from tw_identity.approval_output_drafts where id=$2`,[submission,draft]);
 const charge=()=>one('select tw_identity.destination_charged_bytes($1)::int v',[destination]);
 const list=()=>one('select tw_identity.released_output_list($1) v',[submission]);
 const ordinary=(revision,key,bytes,sha,target=slot)=>one('select tw_identity.service_reserve_output_attachment($1,$2,$3,$4,$5,$6,$7,$8) v',
   [submission,draft,revision,target,key,bytes,mime,sha]);
 const claim=(res,revision)=>one('select tw_identity.service_claim_output_attachment($1,$2,$3,$4) v',
   [submission,draft,res,revision]);
 const store=c=>query("select tw_identity.record_output_stored($1,$2,$3,'version1')",[c.reservationId,c.attemptId,c.objectId]);
 const commit=(c,sha=c.expectedSha256,session=db)=>one("select tw_identity.service_commit_verified_output($1,$2,$3,$4,$5,$6,'version1',$7,$8,$9) v",
   [submission,draft,c.reservationId,c.attemptId,c.draftRevision,c.objectId,c.expectedBytes,sha,c.expectedMime],session);
 const original=(await ordinary(1,randomUUID(),originalBytes,hash)).reservationId;
 async function single(){
  const initial=await claim(original,1);
  await store(initial);
  return {initial,previous:await commit(initial)};
 }
 const {initial,previous}=publishInitial
  ?await publishInitial({author,destination,submission,draft,original}):await single();
 assert.equal(previous.revision,2);
 const replace=({id=original,target=slot,key=randomUUID(),bytes=replacementBytes,type=mime,rev=2,parent=submission,session=db}={})=>
  one('select tw_identity.reserve_output_replacement($1,$2,$3,$4,$5,$6,$7,$8,$9) v',
   [parent,draft,rev,target,id,key,bytes,type,newHash],session);
 const approve=rev=>one("select tw_identity.approve_and_release_output($1,7,$2,'Approved',true) v",[draft,rev]);
 const cleanup=async()=>{
  const [r]=await query('select cleanup_key from tw_identity.approval_output_reservations where id=$1',[original]);
  return query("select tw_identity.finish_bound_output_cleanup($1,$2,$3,'version1',$4,'fixture','managed')",
    [original,r.cleanup_key,initial.objectId,destination]);
 };
 return {org,group,destination,submission,draft,original,initial,previous,slot,other,applicant,author,approver,
  list,page,charge,ordinary,claim,store,commit,replace,approve,cleanup};
}

async function checkAdmission(){
 const f=await fixture();
 const before=await f.page();
 assert.equal(await f.charge(),50);
 await assert.rejects(f.ordinary(2,randomUUID(),50,newHash),/capacity exceeded/);
 await assert.rejects(f.replace({bytes:51}),/capacity exceeded/);
 await assert.rejects(f.replace({type:'image/png'}),/Slot constraints/);
 await assert.rejects(f.replace({bytes:81}),/Slot constraints/);
 await assert.rejects(f.replace({target:f.other}),/original unavailable/);
 await assert.rejects(f.replace({id:null}),/Original required/);
 await assert.rejects(f.replace({parent:randomUUID()}),/Access denied/);
 await assert.rejects(f.replace({rev:1}),/revision conflict/);
 await act(f.applicant);
 await assert.rejects(f.replace(),/Access denied/);
 await act(f.approver);
 await assert.rejects(f.replace(),/Access denied/);
 await act(f.author);
 assert.deepEqual(await f.page(),before);
 const key=randomUUID(),r=await f.replace({key});
 assert.deepEqual(await f.replace({key}),r);
 await assert.rejects(f.ordinary(2,key,50,newHash),/reservation conflict/);
 await assert.rejects(f.replace({key,bytes:49}),/reservation conflict/);
 await assert.rejects(f.replace(),/replacement pending/);
 await assert.rejects(f.ordinary(2,randomUUID(),1,hash,f.other),/replacement pending/);
 assert.equal(await f.charge(),100);
 assert.equal((await f.page()).summary.blockingCount,1);
 await query('select tw_identity.cancel_unclaimed_output($1,$2,2)',[f.draft,r.reservationId]);
 assert.deepEqual(await f.page(),before);
 assert.equal(await f.charge(),50);
 await assert.rejects(f.replace({key}),/reservation conflict/);
 await f.replace();
 console.log('PASS scope, slot limits, quota, retry and unclaimed cancellation');
}

async function checkRetention(){
 const f=await fixture(),before=await f.page();
 await query('insert into tw_identity.storage_attempts_v2 values(null,$1,$2)',[f.original,f.initial.objectId]);
 await assert.rejects(f.replace(),/cleanup path unavailable/);
 assert.equal(await f.charge(),50);
 assert.deepEqual(await f.page(),before);
 // Independently demonstrate why admitting this swap would strand the draft.
 await query('select tw_identity.request_output_cleanup($1,$2,2)',[f.draft,f.original]);
 await assert.rejects(f.cleanup(),/capacity retained/);
 assert.equal(await f.charge(),50);
 await act(f.approver);
 await assert.rejects(f.approve(3),/not ready/);
 const m=await fixture();
 await query('insert into tw_identity.multipart_upload_sessions values($1)',[m.original]);
 await assert.rejects(m.replace(),/cleanup path unavailable/);
 assert.equal(await m.charge(),50);
 console.log('PASS unsupported original rejected before reservation, canonical charge retained');
}

async function checkStale(){
 const f=await fixture(),r=await f.replace();
 await query('select tw_identity.request_output_cleanup($1,$2,2)',[f.draft,f.original]);
 await assert.rejects(f.claim(r.reservationId,2),/revision conflict/);
 await assert.rejects(f.claim(r.reservationId,3),/revision conflict/);
 await query('select tw_identity.cancel_unclaimed_output($1,$2,3)',[f.draft,r.reservationId]);
 assert.equal(await f.charge(),50);
 const g=await fixture(),reserved=await g.replace();
 await assert.rejects(query('update tw_identity.approval_output_reservations set replaces_id=null,replaces_revision=null where id=$1',[reserved.reservationId]),/replacement is immutable/);
 await query("update tw_identity.approval_output_reservations set expires_at=now()-interval '1 minute' where id=$1",[reserved.reservationId]);
 await assert.rejects(g.claim(reserved.reservationId,2),/reservation unavailable/);
 assert.equal((await g.page()).items.find(i=>i.reservationId===g.original).status,'committed');
 assert.equal(await g.charge(),100);
 console.log('PASS stale claim, immutable target and expiry');
}

async function checkSwap(){
 const f=await fixture();
 const r=await f.replace(),c=await f.claim(r.reservationId,2);
 assert.notEqual(c.objectId,f.initial.objectId);
 await f.store(c);
 const before=await f.page();
 assert.equal(before.summary.revision,2);
 assert.equal(before.items.find(i=>i.reservationId===f.original).status,'committed');
 await assert.rejects(f.commit(c,hash),/verification mismatch/);
 assert.deepEqual(await f.page(),before);
 await db.exec('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false');
 await assert.rejects(f.commit(c),/transfer unavailable/);
 await db.exec('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true');
 await act(f.approver);
 await assert.rejects(f.commit(c),/Access denied/);
 await assert.rejects(f.approve(2),/not ready/);
 await act(f.author);
 // Force an error after both row transitions, at the parent's revision write.
 await db.exec(`create function public.reject_swap() returns trigger language plpgsql as $$
  begin
   if (select count(*) from tw_identity.approval_output_reservations where draft_id=new.id
       and committed_at is not null and released_at is null)=2
      and exists(select from tw_identity.approval_output_reservations where draft_id=new.id and cleanup_key is not null)
   then raise exception 'Injected late rollback';end if;
   raise exception 'Expected swap not observed';
  end $$;
  create trigger fail_swap before update on tw_identity.approval_output_drafts for each row execute function public.reject_swap();`);
 await assert.rejects(f.commit(c),/Injected late rollback/);
 await db.exec('drop trigger fail_swap on tw_identity.approval_output_drafts;drop function public.reject_swap()');
 assert.deepEqual(await f.page(),before);
 assert.equal(await f.charge(),100);
 const receipt=await f.commit(c);
 assert.equal(receipt.revision,3);
 assert.notEqual(receipt.attachmentId,f.previous.attachmentId);
 const swapped=await f.page();
 assert.equal(swapped.summary.slotCounts.find(s=>s.slotId===f.slot).committedCount,1);
 assert.equal(swapped.items.find(i=>i.reservationId===f.original).status,'removal_pending');
 assert.equal(swapped.items.find(i=>i.reservationId===r.reservationId).status,'committed');
 await assert.rejects(f.commit(c),/revision conflict/);
 assert.deepEqual(await f.page(),swapped);
 assert.equal(await f.charge(),100);
 await act(f.applicant);
 assert.deepEqual((await f.list()).items,[]);
 await act(f.approver);
 await assert.rejects(f.approve(3),/not ready/);
 await f.cleanup();
 await f.cleanup();
 assert.equal(await f.charge(),60);
 const clean=await f.page();
 assert.equal(clean.summary.revision,4);
 assert.equal(clean.summary.canReviewRelease,true);
 assert.deepEqual(clean.items.map(i=>i.reservationId),[r.reservationId]);
 await f.approve(4);
 await act(f.applicant);
 const items=(await f.list()).items;
 assert.deepEqual(items.map(i=>i.attachmentId),[receipt.attachmentId]);
 assert.equal(items[0].bytes,50);
 await act(f.author);
 await assert.rejects(f.replace({id:r.reservationId,rev:4}),/revision conflict|unavailable|immutable/);
 console.log('PASS verification, late rollback, swap, duplicate completion, legacy cleanup and release');
}

try{
 await install();
 const ctx={db,fixture,query,one,act,sql,section,read,functions,overlap:pg?.overlap};
 if(checkpoint){
  const {checkCheckpoint}=await import('./check-output-checkpoint.mjs');
  await checkCheckpoint(ctx);
 }else if(accounts){
  const {checkAccounts}=await import('./check-output-accounts.mjs');
  await checkAccounts(ctx);
 }else if(maintenance){
  const {checkMaintenance}=await import('./check-output-maintenance.mjs');
  await checkMaintenance(ctx);
 }else if(hosted){
  const {checkHostedRecovery}=await import('./check-output-hosted.mjs');
  await checkHostedRecovery(ctx);
 }else if(upgrade){
  const {checkOutputUpgrade}=await import('./check-output-upgrade.mjs');
  await checkOutputUpgrade(ctx);
 }else if(quota){
  const {checkOutputQuota}=await import('./check-output-quota.mjs');
  await checkOutputQuota(ctx);
 }else{
  await checkAdmission();
  await checkStale();
  await checkRetention();
  await checkSwap();
  if(pg){
   await pg.race(db,fixture);
   const {checkOutputCleanup}=await import('./check-output-cleanup.mjs');
   await checkOutputCleanup(ctx);
  }
 }
}finally{await db.close();}
