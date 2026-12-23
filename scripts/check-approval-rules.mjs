// Repository SQL on a fresh PGlite database. No real group or storage is used.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {approvalFixture} from './check-approval-journey.mjs';
const f=await approvalFixture(null);
const {owner,manager,slots,destination}=f;
const input={p_revision:1,p_repeat:'no_repeat',p_policy:'required_files',p_slots:slots,p_destination:destination,p_ack:true,p_confirm:true};
try{
 const initial=await f.ruleSettings();
 assert.equal(initial.version,null);
 assert.equal(initial.approval.policy,'status_only');
 assert.equal(initial.approval.requireAcknowledgment,false);
 await assert.rejects(f.ruleSettings(f.processor),/Access denied/);
 await assert.rejects(f.publish(f.approver,input),/Access denied/);
 await assert.rejects(f.publish(f.other,input),/Access denied/);
 for(const change of [{p_confirm:false},{p_policy:'status_only'},{p_policy:'optional_files'},{p_slots:[]},{p_slots:[slots[0],slots[0]]},{p_destination:randomUUID()}])
  await assert.rejects(f.publish(owner,{...input,...change}));
 await f.query('update tw_identity.attachment_destinations set enabled=false');
 assert.deepEqual((await f.ruleSettings()).destinations,[]);
 await assert.rejects(f.publish(owner,input),/storage unavailable/);
 await f.query('update tw_identity.attachment_destinations set enabled=true');
 await f.query('update tw_identity.data_intake_gate set attachment_transfers_enabled=false');
 await assert.rejects(f.publish(owner,input),/service unavailable/);
 await f.query('update tw_identity.data_intake_gate set attachment_transfers_enabled=true');
 assert.deepEqual(await f.ruleSettings(),initial);
 assert.equal(await f.scalar('select count(*)::int v from tw_identity.audit'),0);
 const first=await f.publish(manager,input);
 assert.equal(first.intakeOpened,false);
 assert.equal(first.version,1);
 assert.deepEqual((await f.ruleSettings()).approval,first.approval);
 await assert.rejects(f.publish(owner,input),/Revision conflict/);
 const legacy=await f.listen();
 try{
  const path=legacy.origin+'/api/v1/organizations/'+f.org+'/group-directory/'+f.group+'/publish-rules';
  const response=await fetch(path,{method:'POST',headers:{Authorization:'Bearer '+legacy.ownerToken,'Content-Type':'application/json'},
   body:JSON.stringify({expectedRevision:2,repeatPolicy:'after_closure'})});
  assert.equal(response.status,409);
  assert.equal((await f.ruleSettings()).version,1);
 }finally{await legacy.stop();}
 await assert.rejects(f.query('update tw_identity.approval_output_rule_versions set require_acknowledgment=false'),/immutable/);
 console.log('PASS paused group, manager and owner scope, rollback, storage gate, stale revision and immutable version');
 const optional=await f.publish(owner,{...input,p_revision:2,p_policy:'optional_files',p_slots:[{...slots[0],minFiles:0}]});
 assert.equal(optional.version,2);
 assert.equal(await f.scalar('select require_acknowledgment v from tw_identity.approval_output_rule_versions where rule_version=1'),true);
 assert.equal((await f.control()).canOpen,true);
 await assert.rejects(f.transition(f.processor,3,'open',true),/Access denied/);
 await assert.rejects(f.transition(owner,3,'open',false),/Invalid command/);
 await f.query("update tw_identity.group_intake_settings set eligibility_mode='restricted'");
 assert.equal((await f.control()).canOpen,false);
 await assert.rejects(f.transition(owner,3,'open',true),/transition unavailable/);
 await f.query("update tw_identity.group_intake_settings set eligibility_mode='open_authenticated'");
 assert.equal((await f.transition(f.manager,3,'open',true)).revision,4);
 await assert.rejects(f.transition(owner,3,'open',true),/Revision conflict/);
 assert.equal((await f.transition(owner,4,'pause',true)).status,'paused');
 assert.equal((await f.transition(owner,5,'open',true)).publishedVersion,2);
 assert.equal(await f.scalar("select count(*)::int v from tw_identity.audit where event='data_intake_open'"),2);
 console.log('PASS intake permissions, eligibility, confirmation, stale command, pause and reopen');
 const initialDraft=await f.createDraft(2);
 await assert.rejects(f.mine(f.other),/Access denied/);
 await assert.rejects(f.draftCommand('submit',1),/Meaningful intake required/);
 await assert.rejects(f.draftCommand('save',2,{[f.field]:'stale'}),/Revision conflict/);
 await f.transition(owner,6,'pause',true);
 await assert.rejects(f.draftCommand('save',1,{[f.field]:'paused'}),/Access denied/);
 const discarded=await f.draftCommand('discard',1);
 assert.deepEqual(await f.draftCommand('discard',1),discarded);
 assert.equal(discarded.status,'discarded');
 assert.equal(discarded.submissionId,initialDraft.submissionId);
 await f.transition(owner,7,'open',true);
 const sent=await f.submit();
 assert.deepEqual(await f.draftCommand('submit',2),sent);
 assert.equal(sent.values[f.field],'Application for review');
 assert.equal(await f.scalar("select count(*)::int v from tw_identity.audit where event='data_submission_received'"),1);
 console.log('PASS draft ownership, required content, pause, discard, duplicate submit and receipt');
 await assert.rejects(f.publish(owner,{...input,p_revision:8}),/Pause intake/);
 await f.staff('start_review',3);
 const draft=await f.outputs(f.processor,{kind:'create',caseRevision:4});
 await f.outputs(f.approver,{kind:'approve_release',draftId:draft.draftId,caseRevision:4,revision:1,confirm:true,reason:'No document needed'});
 assert.equal((await f.history()).workflow.outputReceipt,undefined);
 await f.staff('close',5);
 console.log('PASS optional release with no documents has no acknowledgment requirement');
 const server=await f.listen(false);
 try{
  const url=server.origin+'/api/v1/organizations/'+f.org+'/group-directory/'+f.group+'/approval-rules';
  for(const method of ['GET','POST'])assert.equal((await fetch(url,{method,headers:{Authorization:'Bearer '+server.ownerToken}})).status,503);
 }finally{await server.stop();}
}finally{await f.close();}
const status=await approvalFixture(null);
try{
 const publication=await status.publish(status.owner,{...input,p_policy:'status_only',p_slots:[],p_destination:null,p_ack:false});
 assert.equal(publication.approval.policy,'status_only');
 await status.transition(status.owner,2,'open',true);
 await status.submit();
 await status.staff('start_review',3);
 await status.staff('approve',4);
 await status.staff('close',5);
 assert.equal((await status.history()).workflow.outputReceipt,undefined);
 console.log('PASS publication routes disabled by default and status-only processing unchanged');
}finally{await status.close();}
