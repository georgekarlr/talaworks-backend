// Only for the temporary two-session PostgreSQL rehearsal.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {checkRestart} from './check-output-recovery.mjs';

async function prepared(ctx,setup,expired=true){
 const {query,one,db}=ctx;
 const f=await setup(ctx);
 const receipt=await f.swap();
 // Seed a historical approval before the renewal tests. Keep the real clock,
 // transition trigger and production five-minute decision window unchanged.
 if(expired)await db.exec("alter table tw_identity.storage_removal_jobs_v3 alter column requested_at set default clock_timestamp()-interval '14 minutes'");
 let job;
 try{job=await f.request(f.author);}
 finally{if(expired)await db.exec('alter table tw_identity.storage_removal_jobs_v3 alter column requested_at set default clock_timestamp()');}
 if(expired){
  await query(`update tw_identity.storage_removal_jobs_v3 set state='approved',approved_by=$2,
   approved_at=requested_at+interval '1 minute',approval_expires_at=requested_at+interval '6 minutes'
   where job_id=$1`,[job,f.approver]);
 }else await f.approveJob(f.approver,job);
 const review=(actor=f.approver)=>f.asUser(actor,()=>one('select tw_identity.review_output_renewal_v4($1) v',[job]));
 const args=({id=f.original,revision=3,prior=job,key=randomUUID(),confirm=true}={})=>[job,id,revision,prior,key,confirm];
 const renewAsSession=(params,session=db)=>one('select tw_identity.renew_output_cleanup_v4($1,$2,$3,$4,$5,$6) v',args(params),session);
 const renew=(params={},actor=f.approver)=>f.asUser(actor,()=>renewAsSession(params));
 const spendRenewed=(approval,session=db)=>one("select tw_identity.dispatch_output_cleanup_v4($1,'fixture-writer',$2) v",[job,approval],session);
 const history=()=>one(`select jsonb_build_object('initial',approved_at,'expires',approval_expires_at,'owner',approved_by,
  'renewals',output_renewals,'state',state,'dispatch',dispatch_id) v from tw_identity.storage_removal_jobs_v3 where job_id=$1`,[job]);
 return {...f,job,receipt,review,renewAsSession,renew,history,spendRenewed};
}

async function checkExpiry(ctx,setup,simulatedProvider){
 const fresh=await prepared(ctx,setup,false);
 assert.equal((await fresh.review()).expired,false);
 await assert.rejects(fresh.renew(),/expired approval required/);
 const f=await prepared(ctx,setup);
 const before=await f.history(),review=await f.review();
 assert.equal(review.expired,true);
 assert.equal(review.approvalId,f.job);
 assert.deepEqual(Object.keys(review).sort(),['approvalId','bytes','draftId','expired','expiresAt','jobId','mime','reservationId','revision','slotId','submissionId']);
 await assert.rejects(f.spend(f.job),/Current output approval required/);
 await assert.rejects(f.renew({confirm:false}),/Explicit output renewal/);
 await assert.rejects(f.renew({id:randomUUID()}),/scope changed/);
 await assert.rejects(f.renew({revision:2}),/scope changed/);
 await assert.rejects(f.renew({prior:randomUUID()}),/expired approval required/);
 await assert.rejects(f.renew({},f.author),/Independent owner/);
 await assert.rejects(f.renew({},f.applicant),/Independent owner/);
 assert.deepEqual(await f.history(),before);
 const key=randomUUID(),receipt=await f.renew({key});
 assert.deepEqual(await f.renew({key}),receipt);
 assert.notEqual(receipt.approvalId,f.job);
 assert.equal((await f.review()).expired,false);
 await assert.rejects(f.renew({key,prior:receipt.approvalId}),/replay conflict/);
 await assert.rejects(f.renew(),/expired approval required/);
 const after=await f.history();
 assert.equal(after.renewals.length,1);
 assert.equal(after.renewals[0].approval_id,receipt.approvalId);
 assert.equal(Date.parse(after.renewals[0].expires_at)-Date.parse(after.renewals[0].approved_at),300000);
 assert.deepEqual({...after,renewals:null},before);
 assert.equal(await ctx.one("select count(*)::int v from tw_identity.audit where event='output_cleanup_renewed' and target_id=$1",[f.job]),1);
 assert.equal(await f.charge(),100);
 await assert.rejects(f.spend(f.job),/Current output approval required/);
 await assert.rejects(f.spendRenewed(randomUUID()),/Current output approval required/);
 const spent=await f.spendRenewed(receipt.approvalId);
 assert.equal(spent.expiresAt,receipt.expiresAt);
 await assert.rejects(f.renew({key}),/job conflict/);
 const provider=simulatedProvider(f);
 const proof=await provider.remove(spent,new AbortController().signal);
 assert.equal(proof.status,'observed');
 await f.record(f.job,spent.dispatchId,proof.digest,true);
 await f.record(f.job,spent.dispatchId,proof.digest,true);
 assert.equal(await f.charge(),60);
 assert.equal((await f.page()).summary.revision,4);
 assert.equal(provider.calls.deletes,1);
 await assert.rejects(f.renew(),/revision required|job conflict/);
 assert.deepEqual((await f.history()).renewals,after.renewals);
 console.log('PASS expired approval, scoped owner confirmation, exact retry and once-only cleanup');
}

async function checkAuthority(ctx,setup){
 const {query}=ctx;
 const f=await prepared(ctx,setup);
 const previous=await f.history();
 await query("update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false");
 await assert.rejects(f.renew(),/Independent owner/);
 await query("update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true");
 await query("delete from public.staff where org_id=$1 and actor_id=$2",[f.org,f.author]);
 await assert.rejects(f.renew(),/Independent owner/);
 await query("insert into public.staff values($1,$2,$3,'Processor')",[f.org,f.group,f.author]);
 await query("update tw_identity.memberships set status='inactive' where org_id=$1",[f.org]);
 await assert.rejects(f.renew(),/Independent owner/);
 const next=randomUUID();
 await query('insert into tw_identity.principals values($1)',[next]);
 await query("insert into tw_identity.memberships values($1,$2,'active')",[f.org,next]);
 await query("update tw_identity.organizations set owner_id=$2 where id=$1",[f.org,next]);
 await assert.rejects(f.review(),/Independent owner/);
 assert.deepEqual(await f.history(),previous);
 const receipt=await f.renew({},next);
 const history=await f.history();
 assert.equal(history.owner,previous.owner);
 assert.equal(history.renewals[0].owner_id,next);
 await assert.rejects(query('update tw_identity.storage_removal_jobs_v3 set output_renewals=null where job_id=$1',[f.job]),/renewal history immutable/);
 await assert.rejects(query("update tw_identity.storage_removal_jobs_v3 set approval_expires_at=now()+interval '5 minutes' where job_id=$1",[f.job]),/Removal transition denied/);
 await query("update tw_identity.memberships set status='inactive' where org_id=$1 and principal_id=$2",[f.org,next]);
 await assert.rejects(f.spendRenewed(receipt.approvalId),/Independent owner/);
 assert.deepEqual(await f.history(),history);
 const stale=await prepared(ctx,setup);
 await query("update tw_identity.approval_output_drafts set revision=revision+1 where id=$1",[stale.draft]);
 await assert.rejects(stale.renew(),/Retired output revision/);
 assert.equal((await stale.history()).renewals,null);
 const changed=await prepared(ctx,setup);
 await query("update public.bindings set fingerprint=repeat('0',64) where destination=$1",[changed.destination]);
 await assert.rejects(changed.renew(),/target unavailable/);
 assert.equal(await changed.charge(),100);
 console.log('PASS live roles, owner succession, immutable history, changed revision and destination');
}

async function checkRollback(ctx,setup){
 const f=await prepared(ctx,setup),before=await f.history(),key=randomUUID();
 await ctx.db.exec(`create function public.reject_renewal() returns trigger language plpgsql as $$
  begin
   if new.event='output_cleanup_renewed' and exists(select from tw_identity.storage_removal_jobs_v3 j
     where j.job_id=new.target_id and cardinality(j.output_renewals)=1)
   then raise exception 'Simulated audit rejection';end if;
   return new;
  end $$;
  create trigger reject_renewal before insert on tw_identity.audit for each row execute function public.reject_renewal();`);
 try{await assert.rejects(f.renew({key}),/Simulated audit rejection/);}
 finally{await ctx.db.exec('drop trigger reject_renewal on tw_identity.audit;drop function public.reject_renewal()');}
 assert.deepEqual(await f.history(),before);
 await assert.rejects(f.spend(f.job),/Current output approval required/);
 await f.renew({key});
 assert.equal((await f.history()).renewals.length,1);
 assert.equal(await f.charge(),100);
 console.log('PASS failed audit rolls back renewal and keeps the prior approval expired');
}

async function checkRaces(ctx,setup){
 const {db,overlap}=ctx;
 const peerRenew=async(f,params,peer)=>{
  await peer.query('set session authorization authenticator;set role authenticated');
  try{return await f.renewAsSession(params,peer);}
  finally{await peer.query('reset role;reset session authorization');}
 };
 for(const same of [false,true]){
  const f=await prepared(ctx,setup),key=randomUUID();
  const {winner,result}=await overlap(db,f.approver,()=>f.renew({key}),
   peer=>peerRenew(f,{key:same?key:randomUUID()},peer));
  if(same){
   assert.ifError(result.error);
   assert.deepEqual(result.value,winner);
  }else{
   assert.equal(result.error?.code,'40001');
   assert.match(result.error.message,/Current expired/);
  }
  assert.equal((await f.history()).renewals.length,1);
  assert.equal(await ctx.one("select count(*)::int v from tw_identity.audit where event='output_cleanup_renewed' and target_id=$1",[f.job]),1);
  assert.equal(await f.charge(),100);
  console.log('PASS competing owner decisions',same?'matching retry':'different requests');
 }
 const f=await prepared(ctx,setup);
 const attempt=await overlap(db,f.author,()=>f.renew(),peer=>f.spend(f.job,'stale-worker',peer));
 assert.equal(attempt.result.error?.code,'42501');
 assert.equal((await f.history()).state,'approved');
 const id=attempt.winner.approvalId;
 const race=await overlap(db,f.author,()=>f.spendRenewed(id),peer=>f.spendRenewed(id,peer));
 assert.equal(race.result.error?.code,'40001');
 assert.equal((await f.history()).dispatch,race.winner.dispatchId);
 await f.record(f.job,race.winner.dispatchId,null,false);
 await assert.rejects(f.renew(),/job conflict/);
 await assert.rejects(f.spendRenewed(id),/job conflict/);
 assert.equal(await f.state(f.job),'unknown');
 assert.equal(await f.charge(),100);
 console.log('PASS stale queued worker denied, single renewed dispatch, unknown outcome remains terminal');
}

async function checkSuccessiveExpiry(ctx,setup){
 const f=await prepared(ctx,setup);
 // Seed one earlier decision in the disposable session. Use the real
 // append-only trigger and the same owner identity as a normal renewal.
 await ctx.db.exec(`create function pg_temp.past_renewal(p_job uuid) returns void
  language sql security definer set search_path='' as $$
   update tw_identity.storage_removal_jobs_v3 set output_renewals=array[
    row(gen_random_uuid(),job_id,gen_random_uuid(),approved_by,
     approval_expires_at+interval '1 minute',approval_expires_at+interval '6 minutes')::tw_identity.output_renewal_v4]
   where job_id=p_job and state='approved' and approved_by=tw_identity.actor()
  $$`);
 try{await f.asUser(f.approver,()=>ctx.query('select pg_temp.past_renewal($1)',[f.job]));}
 finally{await ctx.db.exec('drop function pg_temp.past_renewal(uuid)');}
 const first=(await f.history()).renewals[0],review=await f.review();
 assert.equal(review.expired,true);
 assert.equal(review.approvalId,first.approval_id);
 await assert.rejects(f.spendRenewed(first.approval_id),/Current output approval/);
 await assert.rejects(f.renew({prior:f.job}),/Current expired approval/);
 const replay=await f.renew({key:first.request_key});
 assert.equal(replay.approvalId,first.approval_id);
 assert.equal(replay.expiresAt,Date.parse(first.expires_at));
 const second=await f.renew({prior:review.approvalId});
 await assert.rejects(f.renew({key:first.request_key}),/replay conflict/);
 await assert.rejects(f.spendRenewed(first.approval_id),/Current output approval/);
 const history=await f.history();
 assert.equal(history.renewals.length,2);
 assert.deepEqual(history.renewals[0],first);
 assert.equal(history.renewals[1].prior_id,first.approval_id);
 assert.equal(history.renewals[1].approval_id,second.approvalId);
 assert.equal((await f.spendRenewed(second.approvalId)).expiresAt,second.expiresAt);
 assert.equal(await f.charge(),100);
 console.log('PASS successive expirations preserve prior decisions and reject superseded approval IDs');
 return f;
}

export async function checkOutputRenewal(ctx,setup,simulatedProvider){
 await checkExpiry(ctx,setup,simulatedProvider);
 await checkAuthority(ctx,setup);
 await checkSuccessiveExpiry(ctx,setup);
 await checkRollback(ctx,setup);
 await checkRaces(ctx,setup);
 const f=await prepared(ctx,setup);
 await checkRestart(ctx,f,simulatedProvider(f),await f.renew());
}

export {prepared,checkSuccessiveExpiry};
