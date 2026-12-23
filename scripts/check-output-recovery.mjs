// Run only inside the temporary two-session database from the replacement suite.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {createOutputDeletion} from '../src/storage/exact-version-removal.ts';
import {createRemovalInspection,observationDigest} from '../src/storage/exact-version-inspection.ts';
import {createRenewedOutputCleanupStart,createOutputCleanupStart,createOutputCleanupRecovery} from '../src/storage/output-cleanup-recovery.ts';

const mode='talaworks_managed',writer='test-writer';
const signal=()=>new AbortController().signal;
const database=({one,query})=>{
 const acknowledge=t=>query('select tw_identity.acknowledge_output_deletion_v4($1,$2,$3,$4,$5,$6,$7,$8)',
   [t.jobId,t.dispatchId,t.attemptId,t.destinationId,t.fingerprint,t.objectId,t.generation,t.bytes]);
 const lookup=(job,ref)=>one('select tw_identity.output_cleanup_dispatch_v4($1,$2) v',[job,ref]);
 const load=(job,dispatch,ref)=>one('select tw_identity.inspect_output_cleanup_v4($1,$2,$3) v',[job,dispatch,ref]);
 const settle=(job,dispatch,ref,ack,until,digest,session)=>one('select tw_identity.finish_output_recheck_v4($1,$2,$3,$4,$5,$6) v',
  [job,dispatch,ref,ack,until,digest],session);
 return {acknowledge,lookup,load,settle};
};
function startCleanup(ctx,f,provider,renewal){
 const {acknowledge}=database(ctx);
 const ports={
  remove:createOutputDeletion(f.config,mode,provider.http),acknowledge,
  unknown:(job,dispatch)=>f.record(job,dispatch,null,false)
 };
 if(!renewal)return createOutputCleanupStart({...ports,spend:f.spend});
 const start=createRenewedOutputCleanupStart({...ports,spendRenewed:(job,ref,approval)=>
  ctx.one('select tw_identity.dispatch_output_cleanup_v4($1,$2,$3) v',[job,ref,approval])});
 return (job,ref,signal)=>start(job,ref,renewal,signal);
}

// This transport never forwards a mutating request, even to the simulated store.
function inventory(f,provider,scenario='normal'){
 const requests=[];
 const http=async(url,init)=>{
  const method=new URL(url).pathname.split('/').at(-1);
  requests.push(method);
  if(!['b2_authorize_account','b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files'].includes(method))
   throw Error('Unexpected inspection method');
  const data=await (await provider.http(url,init)).json();
  if(method==='b2_authorize_account'&&scenario!=='excess privilege')
   data.apiInfo.storageApi.allowed.capabilities=['listBuckets','listFiles'];
  if(method==='b2_list_file_versions'){
   if(scenario==='offline')throw Error('Listing interrupted');
   if(scenario==='partial')data.nextFileName='another-page';
   if(scenario==='ambiguous')data.files=[{fileId:'unexpected'}];
  }
  if(method==='b2_list_unfinished_large_files'&&scenario==='unfinished')data.files=[{}];
  return Response.json(data);
 };
 const inspect=createRemovalInspection({...f.config,keyId:'inventory-fixture',applicationKey:'separate-inventory-fixture'},mode,http);
 return {inspect,requests};
}

export async function checkRestart(ctx,f,provider,renewal){
 const retained=f.receipt.bytes+10;
 const pending=retained+f.initial.expectedBytes;
 const start=startCleanup(ctx,f,provider,renewal);
 const result=await start(f.job,writer,signal());
 assert.equal(result.status,'pending');
 assert.equal(provider.calls.deletes,1);
 assert.equal(await f.state(f.job),'spent');
 assert.equal(await f.charge(),pending);
 assert.equal((await f.page()).summary.revision,3);
 // Simulate a new process with only the original job reference, read-only
 // credentials and the existing operator's writer assurance reference.
 const {lookup,load,settle}=database(ctx);
 await assert.rejects(lookup(f.job,'incorrect'),/no rows/);
 const id=await lookup(f.job,writer);
 assert.equal(id,result.dispatchId);
 const target=await load(f.job,id,writer);
 assert.equal(target.state,'acknowledged');
 assert.equal('expiresAt' in target,false);
 const digest=observationDigest(target);
 await ctx.db.exec('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=false');
 await assert.rejects(load(f.job,id,writer),/inspection unavailable/);
 await assert.rejects(settle(f.job,id,writer,target.acknowledgedAt,target.inspectUntil,digest),/inspection unavailable/);
 await ctx.db.exec('update tw_identity.data_intake_gate set staff_output_cleanup_worker_enabled=true');
 await assert.rejects(settle(f.job,id,writer,target.acknowledgedAt,Date.now()-1,digest),/inspection expired/);
 await assert.rejects(settle(f.job,id,writer,target.acknowledgedAt,target.inspectUntil,'0'.repeat(64)),/evidence mismatch/);
 for(const scenario of ['offline','partial','unfinished','ambiguous','excess privilege']){
  const {inspect,requests}=inventory(f,provider,scenario);
  const recover=createOutputCleanupRecovery({load,inspect,settle});
  assert.deepEqual(await recover(f.job,id,writer,signal()),{status:'held'});
  assert.equal(requests.includes('b2_delete_file_version'),false);
  assert.equal(await f.charge(),pending);
 }
 const {inspect,requests}=inventory(f,provider);
 const recover=createOutputCleanupRecovery({load,inspect,settle:async(...args)=>{
  await settle(...args);
  throw Error('Lost settlement receipt');
 }});
 await assert.rejects(recover(f.job,id,writer,signal()),/Lost settlement receipt/);
 assert.deepEqual(requests,['b2_authorize_account','b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files']);
 assert.equal(await f.charge(),retained);
 const replay=createOutputCleanupRecovery({load,inspect,settle});
 assert.deepEqual(await replay(f.job,id,writer,signal()),{status:'released'});
 assert.equal(requests.length,4);
 assert.equal(provider.calls.deletes,1);
 assert.equal((await f.page()).summary.revision,4);
 await ctx.act(f.approver);
 await f.approve(4);
 await ctx.act(f.applicant);
 assert.deepEqual((await f.list()).items.map(item=>item.attachmentId),[f.receipt.attachmentId]);
 assert.deepEqual(await replay(f.job,id,writer,signal()),{status:'released'});
 assert.equal(requests.length,4);
 console.log('PASS interrupted inspection, complete inventory, single release and read-only restart after lost settlement reply',renewal?'after renewal':'');
}

async function checkHeld(ctx,f,provider,expected){
 const start=startCleanup(ctx,f,provider);
 const {lookup,load,settle}=database(ctx);
 const {status}=await start(f.job,writer,signal());
 const id=await lookup(f.job,writer);
 const {inspect,requests}=inventory(f,provider);
 const recover=createOutputCleanupRecovery({load,inspect,settle});
 assert.deepEqual(await recover(f.job,id,writer,signal()),{status:expected});
 if(expected==='absent_unconfirmed'){
  assert.equal(status,'unknown');
  const target=await load(f.job,id,writer);
  await assert.rejects(settle(f.job,id,writer,target.acknowledgedAt,target.inspectUntil,observationDigest(target)),/no rows/);
  assert.equal(await f.state(f.job),'unknown');
 }else assert.equal(status,'pending');
 assert.equal(await f.charge(),100);
 await assert.rejects(f.spend(f.job),/job conflict/);
 assert.equal(requests.includes('b2_delete_file_version'),false);
 assert.equal(provider.calls.deletes,1);
 assert.equal((await f.page()).summary.revision,3);
 console.log('PASS inspection retains charge and cannot reissue deletion',expected);
}

async function checkCheckpoint(ctx,f,provider){
 const {acknowledge,load,settle}=database(ctx);
 const spent=await f.spend(f.job,writer);
 const id=spent.dispatchId;
 const remove=createOutputDeletion(f.config,mode,provider.http);
 assert.equal(await remove(spent,signal()),true);
 const noReceipt=await load(f.job,id,writer);
 assert.equal(noReceipt.state,'unconfirmed');
 const {inspect}=inventory(f,provider);
 assert.deepEqual(await createOutputCleanupRecovery({load,inspect,settle})(f.job,id,writer,signal()),{status:'absent_unconfirmed'});
 await assert.rejects(acknowledge({...spent,generation:'other'}),/acknowledgment mismatch/);
 await assert.rejects(acknowledge({...spent,dispatchId:randomUUID()}),/no rows/);
 assert.equal(await f.charge(),100);
 await acknowledge(spent);
 await acknowledge(spent);
 await assert.rejects(settle(f.job,id,writer,noReceipt.acknowledgedAt,noReceipt.inspectUntil,observationDigest(noReceipt)),/no rows/);
 await assert.rejects(settle(f.job,id,writer,'2020-01-01T00:00:00Z',noReceipt.inspectUntil,observationDigest(noReceipt)),/no rows/);
 assert.equal(await f.charge(),100);
 await assert.rejects(ctx.query('update tw_identity.storage_removal_jobs_v3 set output_acknowledged_at=null where job_id=$1',[f.job]),/acknowledgment immutable/);
 const target=await load(f.job,id,writer);
 assert.equal(target.state,'acknowledged');
 assert.equal(await inspect(target,signal()),'absent');
 const commit=session=>settle(f.job,id,writer,target.acknowledgedAt,target.inspectUntil,observationDigest(target),session);
 const race=await ctx.overlap(ctx.db,f.author,()=>commit(),peer=>commit(peer));
 assert.ifError(race.result.error);
 assert.equal(await f.charge(),60);
 assert.equal((await f.page()).summary.revision,4);
 assert.equal(provider.calls.deletes,1);
 console.log('PASS immutable checkpoint, cross-dispatch rejection and overlapping recovery settle once');
}

export async function checkOutputRecovery(ctx,approved,provider){
 for(const [test,scenario,expected] of [
  [checkRestart,'exact'],[checkHeld,'lost reply','absent_unconfirmed'],
  [checkHeld,'still present','present'],[checkCheckpoint,'exact']
 ]){
  const f=await approved(ctx);
  await test(ctx,f,provider(f,scenario),expected);
 }
}
