import assert from 'node:assert/strict';
import {createWorkflowAttachmentDownload} from '../src/workflow/workflow-attachment-download.ts';

// Only synthetic bytes cross this boundary into the browser rehearsal.
export async function verifyWorkflowDownloads(db,row,r,attachmentId,binding){
 const request={organizationId:r.org_id,groupId:r.group_id,applicationId:r.application_id,visitId:r.visit_id,
  stepInstanceId:r.step_instance_id,submissionId:r.submission_id,fieldId:r.field_id,
  submissionRevision:4,access:'applicant',history:false,attachmentId};
 let checks=0;
 const repo={async target(q){
  checks++;
  const {target}=await row('select tw_identity.workflow_download_target($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) as target',
   [q.organizationId,q.groupId,q.applicationId,q.visitId,q.stepInstanceId,q.submissionId,q.fieldId,
    q.submissionRevision,q.access,q.history,q.attachmentId]);
  return target;
 }};
 const read=b=>createWorkflowAttachmentDownload(repo,[b])(r.applicant_id,request,new AbortController().signal);
 const verified=await read(binding);
 assert.equal(verified.toString(),'sample');
 assert.equal(checks,2);

 // Change access after the provider returns its last chunk. The second
 // SQL check must refuse the download even though the content is valid.
 async function denyAfterRead(actor,q,change){
  const before=checks;
  await db.exec('savepoint access_change');
  let changed=false;
  try{
   const store={destinationId:binding.destinationId,reader(ref){
    return {async *read(...args){
     yield* binding.store.reader(ref).read(...args);
     await change();
     changed=true;
    }};
   }};
   const download=createWorkflowAttachmentDownload(repo,[{...binding,store}]);
   await assert.rejects(download(actor,q,new AbortController().signal),/DOWNLOAD_UNAVAILABLE/);
   assert.equal(changed,true);
   assert.equal(checks,before+2);
  }finally{await db.exec('rollback to access_change;release access_change');}
 }
 await denyAfterRead(r.applicant_id,request,()=>db.query(`select tw_identity.workflow_retire_draft_file(org,g,app,visit,step,unit_id,file_field,4,1,4,$1,'detached',true)
  from admission_test.file_case`,[attachmentId]));
 await db.exec('savepoint staff_read');
 try{
  await db.query('select tw_identity.workflow_save_submission(org,g,app,visit,step,unit_id,4,4,answers,true) from admission_test.file_case');
  await db.query('select admission_test.as_actor(3)');
  const {actor,staffPage}=await row(`select tw_identity.actor() as actor,
   tw_identity.workflow_file_page(org,g,app,visit,step,unit_id,file_field,5,'staff',false,null,50) as "staffPage"
   from admission_test.file_case`);
  const staffRequest={...request,access:'staff',submissionRevision:5};
  const staff=await createWorkflowAttachmentDownload(repo,[binding])(actor,staffRequest,new AbortController().signal);
  assert.deepEqual(staff,verified);
  assert.equal(checks,6);
  await denyAfterRead(actor,staffRequest,()=>row('delete from tw_identity.group_grants where group_id=$1 and principal_id=$2 returning principal_id',[r.group_id,actor]));
  console.log('PASS applicant and staff downloads denied on mid-read detachment or revoked permission');
  return {staffPage,bytes:Array.from(staff)};
 }finally{await db.exec('rollback to staff_read;release staff_read');}
}

// Two independent coordinators overlap at the provider boundary. PGlite
// serializes SQL statements. Database lock waits use the two-session runner.
export async function competeForUpload(db,transfer,release,entered){
 const first=transfer();
 try{
  await Promise.race([entered,first.then(()=>assert.fail('Upload did not pause at storage'))]);
  await db.exec('savepoint duplicate_claim');
  try{
   await assert.rejects(transfer(),/TRANSFER_UNCONFIRMED/);
  }finally{await db.exec('rollback to duplicate_claim;release duplicate_claim');}
  await db.exec('savepoint cancel_during_write');
  try{
   await assert.rejects(db.query(`select tw_identity.workflow_retire_draft_file(org,g,app,visit,step,unit_id,file_field,3,1,3,
    (receipt->>'reservationId')::uuid,'cancelled',true) from admission_test.file_case`),{code:'42501',message:'Upload already claimed'});
  }finally{await db.exec('rollback to cancel_during_write;release cancel_during_write');}
 }finally{release();}
 const stored=await first;
 assert.equal((await db.query('select count(*)::int as n from tw_identity.workflow_upload_claims')).rows[0].n,1);
 console.log('PASS overlapping upload and cancellation rejected during the single provider write');
 return stored;
}
