// Only for the disposable PostgreSQL rehearsal. No storage transport.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';

async function pending({db,one},start,kind='multipart'){
 const f=await start();
 const before=await f.charge();
 const {reservationId:id}=await f.replace();
 const c=await f.upload.claim(id,2,kind);
 const held=before+c.expectedBytes;
 const call=({submission=f.submission,draft=f.draft,res=id,revision=2,confirm=true}={},session=db)=>
  one('select tw_identity.cancel_unused_replacement_v4($1,$2,$3,$4,$5) v',[submission,draft,res,revision,confirm],session);
 const cancel=(args,actor=f.author)=>f.asUser(actor,()=>call(args));
 async function peerCancel(peer){
  await peer.query('set session authorization authenticator;set role authenticated');
  try{return await call({},peer);}
  finally{await peer.query('reset role;reset session authorization');}
 }
 const firstDispatch=(session=db)=>one(`select tw_identity.storage_spend_v2($1,gen_random_uuid(),1,$2,
  repeat('a',64),null,null,null,null) v`,[c.attemptId,kind==='multipart'?'start':'put'],session);
 const state=()=>one(`select jsonb_build_object('frozen',a.recovery_frozen_at is not null,
  'settled',a.cleaned_at is not null and a.cleaned_at=r.released_at and a.cleaned_at=a.recovery_frozen_at,
  'generation',a.generation,'receipts',(select count(*) from tw_identity.output_unused_claims_v4 where attempt_id=a.attempt_id),
  'dispatches',(select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id),
  'audits',(select count(*) from tw_identity.audit where target_id=$2 and event='output_replacement_cancelled'))
  v from tw_identity.storage_attempts_v2 a join tw_identity.approval_output_reservations r
  on r.id=a.output_reservation_id where a.attempt_id=$1`,[c.attemptId,f.submission]);
 return {...f,id,c,held,before,call,cancel,peerCancel,firstDispatch,state};
}

async function cancelled(f){
 assert.equal(await f.charge(),f.before);
 assert.deepEqual(await f.state(),{frozen:true,settled:true,generation:null,receipts:1,dispatches:0,audits:1});
 const page=await f.page();
 assert.equal(page.summary.revision,3);
 assert.equal(page.summary.blockingCount,0);
 assert.deepEqual(page.items.map(i=>[i.reservationId,i.status]),[[f.original,'committed']]);
}

async function checkRelease(ctx,start){
 for(const kind of ['single','multipart']){
  const f=await pending(ctx,start,kind);
  assert.equal(await f.charge(),f.held);
  // A saturated admission budget should become available again, too.
  await ctx.query('update tw_identity.storage_destination_budget_v2 set max_held_attempts=1 where destination_id=$1',[f.destination]);
  const budget=()=>ctx.query('select tw_identity.storage_check_budget_v2($1,1,1)',[f.destination]);
  await assert.rejects(budget(),/admission capacity exceeded/);
  const receipt=await f.cancel();
  assert.deepEqual(receipt,{reservationId:f.id,revision:3});
  assert.deepEqual(await f.cancel(),receipt);
  await cancelled(f);
  await budget();
  await assert.rejects(f.firstDispatch(),/Attempt unavailable/);
  await assert.rejects(f.store(f.c),/Unknown output transfer/);
  await assert.rejects(ctx.query('delete from tw_identity.output_unused_claims_v4 where attempt_id=$1',[f.c.attemptId]),/cannot be removed/);
  if(kind==='single'){
   await ctx.act(f.approver);
   await f.approve(3);
   await ctx.act(f.applicant);
   assert.deepEqual((await f.list()).items.map(i=>i.attachmentId),[f.previous.attachmentId]);
  }else{
   const next=await f.replace({rev:3,bytes:f.c.expectedBytes});
   assert.notEqual(next.reservationId,f.id);
   const nextClaim=await f.upload.claim(next.reservationId,3);
   assert.notEqual(nextClaim.objectId,f.c.objectId);
   assert.deepEqual(await f.cancel(),receipt);
   assert.equal(await f.charge(),f.held);
  }
  console.log('PASS unused claim cancellation, replay, admission capacity and original preservation',kind);
 }
}

async function checkScope(ctx,start){
 const f=await pending(ctx,start);
 await assert.rejects(f.call(),/Author confirmation/);
 await assert.rejects(f.cancel({confirm:false}),/Author confirmation/);
 for(const actor of [f.applicant,f.approver])await assert.rejects(f.cancel({},actor),/Access denied/);
 for(const args of [{submission:randomUUID()},{draft:randomUUID()},{res:f.original},{revision:1}]){
  await assert.rejects(f.cancel(args),/Access denied|Unused replacement required/);
 }
 await ctx.query('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false');
 await assert.rejects(f.cancel(),/Cancellation unavailable/);
 await ctx.query('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true');
 await ctx.query('delete from public.staff where actor_id=$1',[f.author]);
 await assert.rejects(f.cancel(),/Access denied/);
 await ctx.query("insert into public.staff values($1,$2,$3,'Processor')",[f.org,f.group,f.author]);
 await assert.rejects(ctx.query('update tw_identity.approval_output_reservations set released_at=now() where id=$1',[f.id]),/capacity retained/);
 await assert.rejects(ctx.query('update tw_identity.storage_attempts_v2 set cleaned_at=now(),recovery_frozen_at=now() where attempt_id=$1',[f.c.attemptId]),/history immutable/);
 await ctx.query('insert into tw_identity.multipart_upload_sessions(object_id) values($1)',[f.c.objectId]);
 await assert.rejects(f.cancel(),/Unused replacement required/);
 assert.equal(await f.charge(),f.held);
 assert.equal((await f.state()).receipts,0);
 console.log('PASS cancellation requires current author, live scope, enabled cleanup and an isolated claim');
}

async function checkGuards(ctx,start){
 const f=await pending(ctx,start);
 const table='tw_identity.storage_dispatch_v2';
 await ctx.db.exec('alter table '+table+' disable trigger storage_dispatch_no_delete_v2');
 try{await assert.rejects(f.cancel(),/Storage history unavailable/);}
 finally{await ctx.db.exec('alter table '+table+' enable trigger storage_dispatch_no_delete_v2');}
 // Even a contradictory reserved phase must never override a durable spend.
 await ctx.query(`insert into tw_identity.storage_dispatch_v2(operation_id,attempt_id,sequence,action,intent_digest)
  values(gen_random_uuid(),$1,1,'start',repeat('a',64))`,[f.c.attemptId]);
 await assert.rejects(f.cancel(),/Unused replacement required/);
 assert.equal(await f.charge(),f.held);
 assert.equal((await f.state()).receipts,0);
 console.log('PASS missing history protection and dispatch without phase update both retain capacity');
}

async function checkResume(ctx,start){
 const f=await pending(ctx,start);
 await f.upload.write(f.c,'version2',{pauseAfter:1});
 await assert.rejects(f.cancel(),/Unused replacement required/);
 const progress=await f.upload.discover(f.id,2);
 assert.equal(progress.confirmedParts,1);
 assert.equal(progress.confirmedBytes,8_388_608);
 assert.equal(progress.sessionId,f.c.attemptId);
 assert.deepEqual(Object.keys(progress).sort(),['bytes','confirmedBytes','confirmedParts','partBytes','partCount','pendingPart','sessionId','state']);
 const w=await f.upload.work(f.id,2,progress.sessionId);
 assert.equal(w.dispatchable,true);
 assert.equal(w.intents.length,1);
 assert.equal(w.generation,null);
 const claim={...w.claim,partBytes:progress.partBytes,partCount:progress.partCount};
 await f.upload.write(claim,w.providerId,{confirmed:w.intents});
 const receipt=await f.upload.publish(claim,w.providerId);
 assert.equal(receipt.revision,3);
 assert.equal(await f.charge(),f.held);
 assert.equal((await f.state()).dispatches,4);
 assert.equal((await f.page()).items.find(i=>i.reservationId===f.id).status,'committed');
 console.log('PASS confirmed first part resumes from persisted progress without another start or duplicate part');
}

async function checkDispatched(ctx,start){
 for(const stage of ['spent','unknown','stored']){
  const f=await pending(ctx,start);
  if(stage==='spent')await f.firstDispatch();
  else await f.upload.write(f.c,'version2',{interrupt:stage==='unknown'?'part':false});
  await assert.rejects(f.cancel(),/Unused replacement required/);
  assert.equal(await f.charge(),f.held);
  const state=await f.state();
  assert.ok(state.dispatches>0);
  assert.equal(state.receipts,0);
  assert.equal(state.frozen,false);
  assert.equal((await f.page()).summary.revision,2);
 }
 console.log('PASS first spend, unknown part and stored version all block unused cancellation');
}

async function checkRollback(ctx,start){
 const f=await pending(ctx,start),before=await f.state();
 await ctx.db.exec(`create function public.reject_cancel() returns trigger language plpgsql as $$
  begin raise exception 'Simulated cancellation audit failure';end $$;
  create trigger reject_cancel before insert on tw_identity.audit for each row
  when (new.event='output_replacement_cancelled') execute function public.reject_cancel();`);
 try{await assert.rejects(f.cancel(),/Simulated cancellation audit failure/);}
 finally{await ctx.db.exec('drop trigger reject_cancel on tw_identity.audit;drop function public.reject_cancel()');}
 assert.deepEqual(await f.state(),before);
 assert.equal(await f.charge(),f.held);
 assert.equal((await f.page()).summary.revision,2);
 await f.cancel();
 await cancelled(f);
 console.log('PASS audit failure rolls back cancellation, receipt, revision and both capacity changes');
}

async function checkRaces(ctx,start){
 const {db,overlap}=ctx;
 for(const mode of ['two cancellations','cancel first','spend first']){
  const f=await pending(ctx,start);
  const {winner,result}=await overlap(db,f.author,()=>mode==='spend first'?f.firstDispatch():f.cancel(),
   peer=>mode==='cancel first'?f.firstDispatch(peer):f.peerCancel(peer));
  if(mode==='two cancellations'){
   assert.ifError(result.error);
   assert.deepEqual(result.value,winner);
  }else{
   assert.equal(result.error?.code,'40001');
   assert.match(result.error.message,mode==='cancel first'?/Attempt unavailable/:/Unused replacement required/);
  }
  if(mode==='spend first'){
   assert.equal(winner,true);
   assert.equal(await f.charge(),f.held);
   assert.deepEqual(await f.state(),{frozen:false,settled:false,generation:null,receipts:0,dispatches:1,audits:0});
  }else await cancelled(f);
  console.log('PASS serialized first dispatch and cancellation',mode);
 }
}

export async function checkUnusedReplacement(ctx,start){
 await checkRelease(ctx,start);
 await checkScope(ctx,start);
 await checkGuards(ctx,start);
 await checkResume(ctx,start);
 await checkDispatched(ctx,start);
 await checkRollback(ctx,start);
 await checkRaces(ctx,start);
}

export {pending};
