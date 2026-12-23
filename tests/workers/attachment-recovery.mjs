import assert from 'node:assert/strict';
import {nativeSession} from '../fixtures/native-session.ts';

// The destination resolver is unavailable. The application's own status
// and cancellation RPCs must still work for the same verified account.
export function attachmentRecovery(config,{principalId,sessionId,submissionId},headers){
 const uid=n=>'51000000-0000-4000-8000-'+String(n).padStart(12,'0');
 const slot={slotId:uid(1),label:'Document',minFiles:1,maxFiles:2,maxBytes:null,allowedMimeTypes:['text/plain']};
 const reserved={reservationId:uid(2),slotId:slot.slotId,bytes:24,mime:'text/plain',expiresAt:Date.now()+60000,
  status:'reserved',attachmentId:null,canRemove:true};
 const pending={...reserved,reservationId:uid(3),status:'unconfirmed',canRemove:false};
 const summary={submissionId,revision:7,ruleVersion:1,canUpload:false,allocationWithinQuota:true,activeCount:2,
  blockingCount:2,attachmentRequirementsMet:false,slotCounts:[{slotId:slot.slotId,activeCount:2,committedCount:0}]};
 const status={submissionId,revision:7,ruleVersion:1,canUpload:false,cleanupAvailable:true,slots:[slot],items:[reserved,pending]};
 const page={summary,cleanupAvailable:true,slots:[slot],items:status.items,nextCursor:null};
 const submitted={submissionId,items:[{attachmentId:uid(4),slotId:slot.slotId,label:slot.label,bytes:24,mime:'text/plain'}],nextCursor:null};
 const cancelled={...status,revision:8,items:[pending]};
 const calls=[];
 let changed=false,checks=0,malformed=false,stale=false;
 async function respond(req){
  const url=new URL(req.url);
  assert.equal(url.origin,config.SUPABASE_URL);
  assert.equal(req.headers.get('authorization'),headers.authorization);
  const name=url.pathname.split('/').at(-1);
  calls.push(name);
  if(name==='user')return Response.json({id:principalId,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01'});
  if(name==='tw_c2_session')return Response.json(nativeSession(principalId,changed&&++checks===3?uid(9):sessionId));
  if(name==='tw_user_storage_resolve_scope')return Response.json({code:'42501'},{status:403});
  const args=await req.json();
  assert.equal(args.p_submission,submissionId);
  switch(name){
   case 'tw_d2_my_attachment_status':
    assert.deepEqual(args,{p_submission:submissionId});
    return Response.json(malformed?{...status,privateField:'never return'}:status);
   case 'tw_d2_my_attachment_page':
    assert.deepEqual(args,{p_submission:submissionId,p_revision:7,p_after:null,p_limit:20});
    return Response.json(page);
   case 'tw_d2_submitted_attachment_page':
    assert.deepEqual(args,{p_submission:submissionId,p_after:null,p_limit:20});
    return Response.json(submitted);
   case 'tw_d2_request_attachment_removal':
    assert.deepEqual(args,{p_submission:submissionId,p_res:args.p_res,p_revision:7,p_confirm:true});
    if(args.p_res===pending.reservationId)return Response.json({code:'40001'},{status:409});
    assert.equal(args.p_res,reserved.reservationId);
    return Response.json(stale?status:cancelled);
   default:assert.fail('Unexpected call '+name);
  }
 }
 async function check(mf,submission,withReceipts=false){
  const cancel=id=>'/attachment-reservations/'+id+'/remove';
  const post={method:'POST',headers:{...headers,'content-type':'application/json'},body:JSON.stringify({expectedRevision:7,confirm:true})};
  async function expect(path,init,code,body,rpc){
   calls.length=0;
   const response=await mf.dispatchFetch(submission+path,init);
   assert.equal(response.status,code,path+' '+calls.join(','));
   assert.equal(response.headers.get('cache-control'),'no-store');
   assert.equal(response.headers.get('access-control-allow-origin'),headers.origin);
   assert.deepEqual(await response.json(),body);
   const verify=['user','tw_c2_session'];
   assert.deepEqual(calls,[...verify,...verify,...verify,...(rpc?[rpc]:[])]);
  }
  const get={headers};
  await expect('/attachments',get,200,status,'tw_d2_my_attachment_status');
  await expect('/draft-attachment-pages?revision=7&limit=20',get,200,page,'tw_d2_my_attachment_page');
  await expect('/submitted-attachment-pages?limit=20',get,200,submitted,'tw_d2_submitted_attachment_page');
  malformed=true;
  await expect('/attachments',get,503,{error:'SERVICE_UNAVAILABLE'},'tw_d2_my_attachment_status');
  changed=true;
  await expect(cancel(reserved.reservationId),post,403,{error:'ACCESS_DENIED'});
  if(withReceipts){
   checks=0;
   await expect('/output-acknowledgment',{...post,headers:{...post.headers,'cf-connecting-ip':'192.0.2.4'},
    body:JSON.stringify({receiptId:uid(5),releaseId:uid(6),confirm:true})},403,{error:'ACCESS_DENIED'});
  }
  changed=false;
  const rpc='tw_d2_request_attachment_removal';
  await expect(cancel(pending.reservationId),post,409,{error:'CONFLICT_REFRESH_AND_RETRY'},rpc);
  stale=true;
  await expect(cancel(reserved.reservationId),post,503,{error:'SERVICE_UNAVAILABLE'},rpc);
  stale=false;
  await expect(cancel(reserved.reservationId),post,200,cancelled,rpc);
 }
 return {respond,check};
}
