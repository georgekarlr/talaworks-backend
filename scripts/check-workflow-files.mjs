import {checkFrozenCleanup} from './check-workflow-frozen-cleanup.mjs';
// Isolated byte-level rehearsal. SQL owns scopes, claims, generations and
// commits. Only the private object store is simulated in memory.
import {verifyWorkflowDownloads,competeForUpload} from './check-workflow-downloads.mjs';
import {recoveryFixture} from './check-workflow-upload-recovery.mjs';
import assert from 'node:assert/strict';
import {createWorkflowAttachmentTransfer} from '../src/workflow/workflow-attachment-transfer.ts';
import {createWorkflowAttachmentCommit} from '../src/workflow/workflow-attachment-commit.ts';

export async function verifyWorkflowFiles(db,fixture){
 const [setup,finish]=fixture.split(/-- BEGIN synthetic readback[\s\S]*?-- END synthetic readback/);
 assert.ok(setup&&finish&&finish.includes('rollback;'));
 await db.exec(setup);
 await db.query('select admission_test.as_actor(2)');
 const row=async(sql,args=[])=>{
  const result=await db.query(sql,args);
  assert.equal(result.rows.length,1);
  return result.rows[0];
 };
 const {receipt}=await row('select receipt from admission_test.file_case');
 const r=await row('select * from tw_identity.workflow_attachment_reservations where id=$1',[receipt.reservationId]);
 const scope={organizationId:r.org_id,groupId:r.group_id,applicantId:r.applicant_id,applicationId:r.application_id,
  visitId:r.visit_id,stepInstanceId:r.step_instance_id,workflowVersion:r.version,submissionId:r.submission_id,templateId:r.form_id,
  visitRevision:r.visit_revision,stepRevision:r.step_revision,submissionRevision:r.submission_revision};
 const request={scope,fieldId:r.field_id,requestKey:r.request_key,bytes:Number(r.expected_bytes),mime:r.expected_mime,sha256:r.expected_sha256};
 const reserved={...scope,visitRevision:receipt.visitRevision,submissionRevision:receipt.submissionRevision};
 const binding={destinationId:r.destination_id,mode:r.binding_mode,fingerprint:r.binding_fingerprint};
 const target={...request,...binding,scope:reserved,reservationId:r.id,objectId:r.object_id,expiresAt:receipt.expiresAt};
 const recovery=recoveryFixture(db,row,r);
 const unused=await recovery.unused();
 const entered=Promise.withResolvers(),resume=Promise.withResolvers();
 let object,corrupt=false,puts=0,reads=0,commits=0,claimConflict=false;
 const signal=new AbortController().signal;
 const store={destinationId:r.destination_id,
  async put(reservation,bytes){
   assert.equal(reservation.objectId,r.object_id);
   assert.equal(++puts,1);
   entered.resolve();
   await resume.promise;
   object=Buffer.from(bytes);
   return {objectId:r.object_id,generation:'local-1'};
  },
  simulateRemoval(){object=undefined;},
  async verifyAbsent(ref){
   assert.deepEqual(ref,{objectId:r.object_id,generation:'local-1'});
   return object===undefined?'verified_absent':'unconfirmed';
  },
  reader(ref){
   assert.deepEqual(ref,{objectId:r.object_id,generation:'local-1'});
   return {async *read(){reads++;yield corrupt?Buffer.alloc(object.length):object;}};
  }
 };
 const repo={
  async claim(s,id){
   assert.deepEqual(s,reserved);
   const {attempt}=await row('select tw_identity.workflow_claim_upload($1) as attempt',[id]).catch(error=>{
    claimConflict=error.code==='23505';throw error;
   });
   return {...target,state:'claimed',transferAttemptId:attempt};
  },
  async recordStored(c,ref){
   await db.query('select tw_identity.workflow_mark_stored($1,$2,$3,$4)',[c.reservationId,c.transferAttemptId,ref.objectId,ref.generation]);
   return this.status(c.scope,c.reservationId);
  },
  async status(s,id){
   assert.deepEqual(s,reserved);
   const stored=await row(`select tw_identity.workflow_check_upload(r),f.attempt_id,f.generation
    from tw_identity.workflow_attachment_reservations r join tw_identity.workflow_stored_files f on f.reservation_id=r.id
    where r.id=$1`,[id]);
   return {...target,transferAttemptId:stored.attempt_id,generation:stored.generation,state:'stored'};
  },
  async lookupCommitted(t){
   const {receipt}=await row('select tw_identity.workflow_verified_receipt($1,$2,$3,$4,$5,$6,$7,$8,$9,true) as receipt',
    [t.reservationId,t.objectId,t.transferAttemptId,t.generation,t.bytes,t.mime,t.sha256,t.destinationId,t.fingerprint]);
   return receipt?{target:t,receipt}:null;
  },
  async commitVerified(t){
   commits++;
   const result=await row('select tw_identity.workflow_commit_verified_file($1,$2,$3,$4,$5,$6,$7,$8,$9) as receipt',
    [t.reservationId,t.objectId,t.transferAttemptId,t.generation,t.bytes,t.mime,t.sha256,t.destinationId,t.fingerprint]);
   return {target:t,receipt:result.receipt};
  }
 };
 const bindings=[{...binding,store}];
 const transfer=()=>createWorkflowAttachmentTransfer(repo,bindings)(request,receipt,Buffer.from('sample'),signal);
 const stored=await competeForUpload(db,transfer,resume.resolve,entered.promise);
 assert.equal(claimConflict,true);
 const commit=()=>createWorkflowAttachmentCommit(repo,bindings);
 corrupt=true;
 await assert.rejects(commit().commit(request,receipt,stored,signal),/COMMIT_UNCONFIRMED/);
 assert.equal((await row('select count(*)::int as n from tw_identity.workflow_verified_files')).n,0);
 corrupt=false;
 const committed=await commit().commit(request,receipt,stored,signal);
 assert.deepEqual(await commit().recover(request,receipt,stored,signal),committed);
 assert.equal(puts,1);
 assert.equal(reads,3);
 const {page,detail}=await row(`select tw_identity.workflow_file_page(org,g,app,visit,step,unit_id,file_field,4,'applicant',false,null,50) as page,
   tw_identity.workflow_unit_detail(org,g,app,visit,step,unit_id,'applicant') as detail from admission_test.file_case`);
 assert.equal(page.items.length,1);
 assert.equal(page.items[0].attachmentId,committed.attachmentId);
 assert.equal(commits,1);
 const download=await verifyWorkflowDownloads(db,row,r,committed.attachmentId,bindings[0]);
 // The draft-detachment scenario rolls SQL back to its savepoint. Restore
 // the synthetic object too, before testing a separate frozen visit.
 const snapshot=object;
 const released=await recovery.detached(committed.attachmentId,{...binding,store},signal);
 object=snapshot;
 const [frozen,settlement]=finish.split('-- BEGIN synthetic settlement');
 assert.ok(frozen&&settlement);
 await db.exec(frozen);
 await checkFrozenCleanup(db,row,r,{...binding,store},signal);
 await db.exec('rollback;');
 console.log('PASS verified file readback, corrupted bytes refused, one commit and one transfer');
 return {page,detail,download,recovery:{organizationId:r.org_id,groupId:r.group_id,...unused,...released}};
}
