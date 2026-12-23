// Stateful database replies for the staff side of the private file fixture.
// The Worker must publish verified bytes before release and use the paged API.
import assert from 'node:assert/strict';

export function approvalRoundtrip({submissionId,draftId,reservationId,slotId,attachmentId,bytes,mime},headers){
 const applicant={principalId:'40000000-0000-4000-8000-000000000010',sessionId:'40000000-0000-4000-8000-000000000011',
  headers:{...headers,authorization:'Bearer synthetic.applicant.access-token','cf-connecting-ip':'192.0.2.3'}};
 const caseRevision=7,slot={slotId,label:'Decision',minFiles:1,maxFiles:2,maxBytes:null,allowedMimeTypes:[mime]};
 const command={caseRevision,command:{kind:'approve_release',caseRevision,draftId,revision:2,confirm:true,reason:'Reviewed'}};
 const receipt={submissionId,draftId,kind:'approve_release',revision:2,caseRevision:8,released:true};
 const documents={submissionId,items:[{attachmentId,slotId,label:slot.label,bytes,mime,available:true}],nextCursor:null};
 const page=ready=>({
  summary:{submissionId,caseRevision,draftId,revision:ready?2:1,policy:'required_files',released:false,
   activeCount:ready?1:0,blockingCount:0,outputRequirementsMet:ready,canReviewRelease:ready,
   slotCounts:[{slotId,activeCount:ready?1:0,committedCount:ready?1:0}]},
  slots:[slot],items:ready?[{reservationId,slotId,bytes,mime,status:'committed',canRemove:true}]:[],
  nextCursor:null,allowedCommands:ready?['reserve','approve_release']:['reserve']
 });
 let released=false;
 function respond(op,payload,published){
  assert.equal(payload.p_submission,submissionId);
  assert.equal(released,false,'No second release');
  if(op==='tw_user_storage_staff_output_page'){
   assert.equal(payload.p_case_revision,caseRevision);
   assert.equal(payload.p_discover,!published);
   assert.equal(payload.p_revision,published?2:null);
   assert.equal(payload.p_limit,10);
   assert.equal(payload.p_after,null);
   return Response.json(page(published));
  }
  assert.equal(op,'tw_user_storage_staff_output_command');
  assert.ok(published);
  assert.equal(payload.p_case_revision,caseRevision);
  assert.deepEqual(payload.p_command,command.command);
  released=true;
  return Response.json(receipt);
 }
 async function check(mf,submission,ready){
  async function expect(path,expected,body,headers){
   const init=body?{headers:{...headers,'content-type':'application/json'},method:'POST',body:JSON.stringify(body)}:{headers};
   const r=await mf.dispatchFetch(submission+path,init);
   assert.equal(r.status,200,path);
   assert.equal(r.headers.get('access-control-allow-origin'),headers.origin);
   assert.equal(r.headers.get('cache-control'),'no-store');
   assert.deepEqual(await r.json(),expected);
  }
  await expect('/staff-output-pages?limit=10&caseRevision=7'+(ready?'&revision=2':''),page(ready),undefined,headers);
  if(!ready)return;
  await expect('/staff-output-commands',receipt,command,headers);
  await expect('/approval-output-pages?limit=10',documents,undefined,applicant.headers);
 }
 function list(payload){
  assert.ok(released);
  assert.equal(payload.p_submission,submissionId);
  assert.equal(payload.p_limit,10);
  assert.equal(payload.p_after,null);
  return Response.json(documents);
 }
 const releaseId='40000000-0000-4000-8000-000000000008',receiptId='40000000-0000-4000-8000-000000000009';
 const outputReceipt={releaseId,documentCount:1,acknowledgedAt:'2026-12-23T01:00:00+00:00'};
 const history={submissionId,workflow:{state:'approved',decision:'approved',closedAt:null,history:[],outputReceipt}};
 let confirmations=0;
 async function acknowledge(req){
  assert.ok(released);
  assert.equal(req.headers.get('authorization'),applicant.headers.authorization);
  assert.deepEqual(await req.json(),{p_id:submissionId,p_receipt:receiptId,p_release:releaseId,p_confirm:true});
  confirmations++;
  return Response.json(history);
 }
 async function confirm(mf,submission){
  assert.equal(confirmations,0);
  const result=await mf.dispatchFetch(submission+'/output-acknowledgment',{method:'POST',
   headers:{...applicant.headers,'content-type':'application/json'},body:JSON.stringify({releaseId,receiptId,confirm:true})});
  assert.equal(result.status,200);
  assert.deepEqual(await result.json(),history);
  assert.equal(confirmations,1);
 }
 return {applicant,caseRevision,respond,check,list,acknowledge,confirm,get released(){return released;}};
}
