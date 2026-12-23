// Disposable PostgreSQL only. Real ledger operations with synthetic provider observations.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {checkOutputInspection} from './check-output-inspection.mjs';
import {checkUnusedReplacement} from './check-output-unused.mjs';
import {checkRestart} from './check-output-recovery.mjs';

const sizes={originalBytes:5_000_001,replacementBytes:10_485_760,slotBytes:10_485_760};
const held=sizes.originalBytes+sizes.replacementBytes+10;

async function install({db,section}){
 const ops='hosted-canonical-operations-13d10h',pub='hosted-canonical-publication-13d10i';
 await db.exec([
  `alter table tw_identity.data_intake_gate add column multipart_sessions_enabled boolean default true,
    add column multipart_cleanup_enabled boolean default true,add column multipart_commit_enabled boolean default true;
   alter table tw_identity.attachment_destinations add column verified_at timestamptz default now();
   alter table tw_identity.attachment_transfer_attempts add column draft_revision integer,add column committed_at timestamptz;
   alter table tw_identity.attachment_reservations add column slot_id uuid,add column expires_at timestamptz;
   update tw_identity.storage_attempt_budget_v2 set max_held_attempts=64,max_held_bytes=536870912;`,
  section('d2-multipart-ledger-candidate','create function tw_identity.require_multipart_ledger','-- Bounded summary'),
  section('d2-managed-binding-candidate','create or replace function tw_identity.runtime_destination_configured','create or replace function tw_identity.attachment_bind_runtime'),
  section(ops,'create function tw_identity.storage_check_budget_v2','create function tw_identity.storage_observe_v2'),
  section('review-storage-identifier-compatibility-phase-49d8','CREATE OR REPLACE FUNCTION tw_identity.storage_observe_v2','COMMIT;'),
  section(ops,'create function tw_identity.storage_mark_unknown_v2','create function tw_attachment_http_private.claim_v2'),
  section(pub,'create function tw_identity.storage_multipart_record_v2','create function tw_identity.storage_publish_single_v2'),
  section(pub,'create function tw_identity.storage_publish_multipart_v2','create function tw_identity.storage_receipt_v2')
 ].join('\n'));
}

async function transfer({one,query},scope,binding){
 const {author,destination,submission,draft}=scope,session=randomUUID();
 await query('insert into tw_identity.storage_destination_budget_v2 values($1,4,33554432) on conflict (destination_id) do nothing',[destination]);
 await query("select set_config('request.jwt.claims',$1,false),set_config('tw.runtime_destinations',$2,false)",
  [JSON.stringify({session_id:session}),JSON.stringify([binding])]);
 const claim=(res,revision,kind='multipart')=>one('select tw_identity.storage_claim_v2($1,$2,$3,$4,$5,7,$6,$7) v',
  [author,session,submission,draft,res,revision,kind]);
 const discover=(id,rev)=>one('select tw_identity.storage_multipart_discover_v2($1,$2,$3,$4,$5,7,$6) v',
  [author,session,submission,draft,id,rev]);
 const work=(id,rev,attempt)=>one('select tw_identity.storage_multipart_work_v2($1,$2,$3,$4,$5,$6,7,$7) v',
  [author,session,attempt,submission,draft,id,rev]);
 async function write(c,generation,{interrupt=false,pauseAfter,confirmed=[]}={}){
  const parts=[...confirmed];
  async function step(action,part,unknown=false){
   const op=randomUUID(),intent='c'.repeat(64),seq=action==='start'?1:action==='finish'?c.partCount+2:part.partNumber+1;
   const args=[author,session,c.attemptId,op,seq,action,intent,part?.partNumber??null,part?.bytes??null,
    part?.sha1??null,part?.sha256??null,action==='start'?null:generation,action==='finish'?JSON.stringify(parts):null];
   assert.equal(await one('select tw_identity.storage_multipart_spend_v2($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13) v',args),true);
   if(unknown)return query('select tw_identity.storage_mark_unknown_v2($1,$2,$3)',[c.attemptId,op,intent]);
   assert.equal(await one('select tw_identity.storage_multipart_record_v2($1,$2,$3,$4,$5) v',
    [c.attemptId,op,intent,'d'.repeat(64),generation]),true);
  }
  if(interrupt==='start')return step('start',null,true);
  if(!parts.length)await step('start');
  for(let n=parts.length+1;n<=c.partCount;n++){
   const offset=(n-1)*c.partBytes;
   const part={partNumber:n,offset,bytes:Math.min(c.partBytes,c.expectedBytes-offset),
    sha1:String(n).repeat(40),sha256:String(n).repeat(64)};
   if(interrupt==='part'&&n===c.partCount)return step('part',part,true);
   await step('part',part);
   parts.push(part);
   if(n===pauseAfter)return;
  }
  await step('finish',null,interrupt==='finish');
 }
 const publish=(c,generation)=>one('select tw_identity.storage_publish_multipart_v2($1,$2,$3,$4,$5,$6,$7) v',
  [author,session,c.attemptId,generation,c.expectedBytes,c.expectedSha256,c.expectedMime]);
 return {claim,write,publish,work,discover};
}

async function start(ctx,setup){
 let upload;
 const f=await setup(ctx,{sizes,publishInitial:async(scope,binding)=>{
  upload=await transfer(ctx,scope,binding);
  const initial=await upload.claim(scope.original,1);
  assert.equal(initial.partBytes,5_000_000);
  await upload.write(initial,'version1');
  return {initial,previous:await upload.publish(initial,'version1')};
 }});
 return {...f,upload};
}

async function originalIntact(f){
 const page=await f.page();
 assert.equal(page.summary.revision,2);
 assert.equal(page.items.find(i=>i.reservationId===f.original).status,'committed');
 assert.equal(await f.charge(),held);
}

async function checkInterrupted(ctx,setup){
 const f=await start(ctx,setup);
 await assert.rejects(f.replace({bytes:sizes.replacementBytes+1}),/Invalid output reservation/);
 const r=await f.replace(),c=await f.upload.claim(r.reservationId,2);
 await f.upload.write(c,'version2',{interrupt:'part'});
 const w=await f.upload.work(r.reservationId,2,c.attemptId);
 assert.equal(w.dispatchable,false);
 assert.equal(w.progress.pendingPart,2);
 await assert.rejects(f.upload.publish(c,'version2'),/Publication unavailable/);
 await originalIntact(f);
 await ctx.act(f.approver);
 await assert.rejects(f.approve(2),/not ready/);
 await ctx.act(f.applicant);
 assert.deepEqual((await f.list()).items,[]);
 console.log('PASS unknown final part retains both charges and original, blocking approval');
}

async function checkSwap(ctx,setup,simulatedProvider){
 const f=await start(ctx,setup);
 const r=await f.replace(),c=await f.upload.claim(r.reservationId,2);
 assert.equal(c.partBytes,8_388_608);
 await f.upload.write(c,'version2');
 // A stored generation alone must not retire the original at commit.
 await assert.rejects(ctx.one("select tw_identity.service_commit_verified_output($1,$2,$3,$4,2,$5,'version2',$6,$7,$8) v",
  [f.submission,f.draft,c.reservationId,c.attemptId,c.objectId,c.expectedBytes,c.expectedSha256,c.expectedMime]),
  /Multipart replacement publication unavailable/);
 await assert.rejects(f.upload.publish(c,'different'),/Publication unavailable/);
 await originalIntact(f);
 await ctx.query('update tw_identity.data_intake_gate set multipart_commit_enabled=false');
 await assert.rejects(f.upload.publish(c,'version2'),/Multipart commit unavailable/);
 await originalIntact(f);
 await ctx.query('update tw_identity.data_intake_gate set multipart_commit_enabled=true');
 const receipt=await f.upload.publish(c,'version2');
 assert.equal(receipt.revision,3);
 await assert.rejects(f.upload.publish(c,'version2'),/Publication unavailable/);
 assert.equal(await f.charge(),held);
 const job=await f.request(f.author);
 await f.approveJob(f.approver,job);
 console.log('PASS multipart publication requires an exact receipt and retires the original once');
 await checkRestart(ctx,{...f,job,receipt},simulatedProvider(f));
 assert.equal(await f.charge(),sizes.replacementBytes+10);
}

// Seed inconsistent historical records directly. The normal publisher rejects
// these before it writes a receipt. Cleanup must independently reject them too.
function inconsistent({query},fault){
 return async(f,seedAttempt)=>{
  const attempt=f.initial.attemptId;
  await seedAttempt(f.original,5_000_000,2);
  const steps=[[1,'start'],[2,'part',1,5_000_000],[3,'part',2,1],[4,'finish']];
  if(fault==='missing')steps.splice(1,1);
  if(fault==='extra')steps.push([5,'put']);
  if(fault==='order')[steps[1][0],steps[2][0]]=[3,2];
  if(fault==='length')steps[2][3]=2;
  for(const [seq,action,n,bytes] of steps){
   const op=randomUUID();
   await query(`insert into tw_identity.storage_dispatch_v2(operation_id,attempt_id,sequence,action,
    part_number,part_length,part_sha1,part_sha256,intent_digest) values($1,$2,$3,$4,$5,$6,$7,$8,repeat('a',64))`,
    [op,attempt,seq,action,n??null,bytes??null,n?'a'.repeat(40):null,n?'b'.repeat(64):null]);
   if(fault==='pending'&&action==='finish')continue;
   await query(`update tw_identity.storage_dispatch_v2 set state='acknowledged',observed_at=clock_timestamp(),
    result_digest=repeat('b',64) where operation_id=$1`,[op]);
  }
  await query(`update tw_identity.storage_attempts_v2 set phase='stored',generation='version1',provider_session='version1',
   published_at=clock_timestamp(),publication_receipt=$2 where attempt_id=$1`,[attempt,JSON.stringify(f.previous)]);
 };
}

async function checkHistory(ctx,setup){
 for(const fault of ['none','missing','extra','order','length','pending']){
  const f=await setup(ctx,{sizes,seedOriginal:inconsistent(ctx,fault)});
  if(fault==='none'){
   await f.replace();
   assert.equal(await f.charge(),held);
   continue;
  }
  await assert.rejects(f.replace(),/cleanup path unavailable/);
  assert.equal(await f.charge(),sizes.originalBytes+10);
  assert.equal((await f.page()).summary.revision,2);
 }
 console.log('PASS missing, extra, misordered, wrong-length and pending multipart records block reservation');
}

async function checkLegacy(ctx,setup){
 const f=await start(ctx,setup);
 await ctx.query('insert into tw_identity.multipart_upload_sessions(output_reservation_id) values($1)',[f.original]);
 await assert.rejects(f.replace(),/cleanup path unavailable/);
 assert.equal(await f.charge(),sizes.originalBytes+10);
 const g=await start(ctx,setup);
 await g.swap();
 const job=await g.request(g.author);
 await g.approveJob(g.approver,job);
 await ctx.query('insert into tw_identity.multipart_upload_sessions(object_id) values($1)',[g.initial.objectId]);
 await assert.rejects(g.spend(job),/target unavailable/);
 assert.equal(await g.state(job),'approved');
 assert.equal(await g.charge(),held);
 console.log('PASS legacy reservation and object conflicts block admission and late dispatch');
}

export async function checkOutputMultipart(ctx,setup,simulatedProvider){
 await install(ctx);
 await checkHistory(ctx,setup);
 await checkLegacy(ctx,setup);
 await checkInterrupted(ctx,setup);
 await checkSwap(ctx,setup,simulatedProvider);
 await checkUnusedReplacement(ctx,()=>start(ctx,setup));
 await checkOutputInspection(ctx,()=>start(ctx,setup));
}

export {install, start};
