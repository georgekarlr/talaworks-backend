// Rehearse the private verifier and release repository against real SQL.
// Only browser-safe pages and receipts leave this fixture.
import assert from 'node:assert/strict';
import {createWorkflowAttachmentAbsenceConfirmation} from '../src/workflow/workflow-attachment-absence.ts';
import {createWorkflowAttachmentRelease} from '../src/workflow/workflow-attachment-release.ts';

const value=async(row,expr,args=[])=>(await row('select tw_identity.'+expr+' as result',args)).result;
export function recoveryFixture(db,row,r){
 const ids=[r.org_id,r.group_id,r.application_id,r.visit_id,r.step_instance_id,r.submission_id,r.field_id];
 const page=revision=>value(row,'workflow_recovery_page($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,null,10)',[...ids,revision,1,revision]);
 const retire=(revision,id,kind)=>value(row,'workflow_retire_draft_file($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,true)',[...ids,revision,1,revision,id,kind]);
 const charged=async()=>Number(await value(row,'destination_charged_bytes($1)',[r.destination_id]));
 async function isolated(work){
  await db.exec('savepoint local_recovery');
  try{return await work();}
  finally{await db.exec('rollback to local_recovery;release local_recovery');}
 }
 return {
  async unused(){
   const reserved=await page(3);
   const {cancelled,receipt}=await isolated(async()=>{
    const receipt=await retire(3,r.id,'cancelled');
    assert.equal(await charged(),0);
    return {cancelled:await page(4),receipt};
   });
   const claimed=await isolated(async()=>{
    await value(row,'workflow_claim_upload($1)',[r.id]);
    return page(3);
   });
   return {reserved,claimed,cancelled,receipt};
  },
  async detached(attachmentId,binding,signal){
   return isolated(async()=>{
    const committed=await page(4);
    await retire(4,attachmentId,'detached');
    const detached=await page(5);
    const target=()=>value(row,'workflow_cleanup_target($1)',[r.id]);
    const pinned=await target();
    const marker=(t,lookup)=>value(row,'workflow_file_absence($1,$2)',[JSON.stringify(t),lookup]);
    const release=(t,lookup)=>value(row,'workflow_release_file($1,$2)',[JSON.stringify(t),lookup]);
    let writes=0;
    const repo={
     target,recordVerifiedAbsent:t=>marker(t,false),lookupVerifiedAbsent:t=>marker(t,true),
     lookupReleased:t=>release(t,true),
     async releaseVerified(t){writes++;await release(t,false);throw Error('Simulated lost response');}
    };
    const confirm=()=>createWorkflowAttachmentAbsenceConfirmation(repo,binding)(pinned.scope,r.id,signal);
    const worker=()=>createWorkflowAttachmentRelease(repo);
    await assert.rejects(confirm(),/ABSENCE_UNCONFIRMED/);
    await assert.rejects(worker().release(pinned,signal),/RELEASE_UNCONFIRMED/);
    assert.equal(writes,0);
    assert.equal(await charged(),6);
    binding.store.simulateRemoval();
    assert.deepEqual(await confirm(),{status:'verified_absent',capacityReleased:false});
    assert.equal(await charged(),6);
    await assert.rejects(worker().release(pinned,signal),/RELEASE_UNCONFIRMED/);
    const receipt=await worker().recover(pinned,signal);
    assert.equal(receipt?.submissionRevision,6);
    assert.deepEqual(await worker().release(pinned,signal),receipt);
    assert.equal(writes,1);
    assert.equal(await charged(),0);
    const removed=await page(6);
    assert.deepEqual([committed,detached,removed].map(p=>p.items[0].state),['committed','detached','removed']);
    console.log('PASS cancelled unused upload, held detached bytes, verified absence and recovered one release');
    return {committed,detached,removed};
   });
  }
 };
}
