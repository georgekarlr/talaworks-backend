// Disposable approval workflow for Node tests and the paired browser rehearsal.
// Real SQL transitions and HTTP handlers, synthetic identities and committed files.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {createRequire} from 'node:module';
import {readFileSync} from 'node:fs';
import {createApp} from '../src/http/app.ts';
const {PGlite}=createRequire(import.meta.url)(process.env.TALAWORKS_TEST_PGLITE||'@electric-sql/pglite');
const source=name=>readFileSync(new URL('../docs/sql/'+name+'-candidate.sql',import.meta.url),'utf8');
function functions(file,...names){
 const text=source(file);
 return names.map(name=>{
  const start=text.search(new RegExp('create (or replace )?function tw_identity\\.'+name+'\\(')),end=text.indexOf('$$;',start);
  assert.ok(start>=0&&end>start,name);
  return text.slice(start,end+3);
 }).join('\n');
}
export async function approvalFixture(required=true,documentCount=1){
 const db=new PGlite();
 const owner=randomUUID(),manager=randomUUID();
 let id,receipt;
 const [org,group,field,applicant,approver,processor,other,slot,destination]=Array.from({length:9},()=>randomUUID());
 const submissionTable=source('d1-data-intake').match(/create table tw_identity\.data_submissions\([\s\S]*?create unique index data_one_draft[^;]+;/);
 assert.ok(submissionTable);
 const query=async(sql,params=[])=>(await db.query(sql,params)).rows;
 const scalar=async(sql,params)=>(await query(sql,params))[0].v;
 await db.exec(`
 create role anon; create role authenticated; create role tw_attachment_service; create role tw_attachment_cleanup;
 -- Reproduce broad default grants in the hosted public schema. Each migration
 -- must explicitly restrict its new functions before the transaction commits.
 create role service_role;
 alter default privileges in schema public grant execute on functions to anon,authenticated,service_role;
 create schema tw_identity; grant usage on schema tw_identity to authenticated;
 create table tw_identity.organizations(id uuid,status text default 'active');
 create table tw_identity.groups(org_id uuid,id uuid,status text,name text,revision integer default 1,owner_id uuid);
 create table tw_identity.intake_rule_versions(org_id uuid,group_id uuid,version int,metadata_fields jsonb,instructions text,repeat_policy text,published_by uuid,primary key(group_id,version),unique(org_id,group_id,version));
 create table tw_identity.group_intake_settings(org_id uuid,group_id uuid,instructions text,metadata_fields jsonb,eligibility_mode text default 'open_authenticated');
 create schema auth;
 create table auth.users(id uuid,email_confirmed_at timestamptz,is_anonymous boolean,email text,banned_until timestamptz);
 create table tw_identity.group_applicants(org_id uuid,group_id uuid,principal_id uuid);
 create table tw_identity.principals(id uuid primary key,state text);
 create table tw_identity.identities(principal_id uuid,kind text,issuer text,subject text,status text);
 ${submissionTable[0]}
 create table tw_identity.data_case_workflow(submission_id uuid primary key,state text,decision text,closed_at timestamptz);
 create table tw_identity.data_case_events(submission_id uuid,revision int,actor_id uuid,state text,reason text,created_at timestamptz default now(),primary key(submission_id,revision));
 create table tw_identity.audit(actor_id uuid,org_id uuid,event text,target_id uuid,group_revision integer);
 create table tw_identity.data_intake_gate(singleton boolean,approval_output_enabled boolean,attachment_reservations_enabled boolean,attachment_transfers_enabled boolean,approval_output_downloads_enabled boolean,attachment_downloads_enabled boolean,attachment_cleanup_enabled boolean);
 insert into tw_identity.data_intake_gate values(true,true,true,true,true,true,true);
 create table tw_identity.attachment_destinations(id uuid,org_id uuid,group_id uuid,quota_bytes bigint,enabled boolean default true,verified_at timestamptz default now(),label text default 'Verified group storage');
 create table tw_identity.approval_output_rule_versions(org_id uuid,group_id uuid,rule_version int,policy text,slots jsonb,destination_id uuid,primary key(group_id,rule_version));
 create table tw_identity.approval_output_drafts(id uuid primary key default gen_random_uuid(),submission_id uuid unique,author_id uuid,case_revision int,revision int default 1);
 create table tw_identity.approval_output_reservations(id uuid default gen_random_uuid(),draft_id uuid,destination_id uuid,slot_id uuid,expected_bytes bigint,expected_mime text,expected_sha256 text,attachment_id uuid,object_id uuid,attempt_id uuid,generation text,committed_at timestamptz,expires_at timestamptz,cleanup_key uuid,released_at timestamptz);
 create table tw_identity.approval_output_releases(draft_id uuid primary key,submission_id uuid unique,case_revision int,draft_revision int,released_by uuid);
 create table tw_identity.attachment_reservations(destination_id uuid,expected_bytes bigint,released_at timestamptz);
 create table roles(actor uuid,org_id uuid,group_id uuid,role_name text);
 create view tw_identity.group_grants as select actor as principal_id,org_id,group_id,role_name as preset from public.roles;
 create function tw_identity.member_of(uuid,uuid) returns boolean language sql stable as $$
  select exists(select 1 from public.roles where org_id=$1 and actor=$2) $$;
 create function tw_identity.actor() returns uuid language sql stable as $$select current_setting('fixture.actor')::uuid$$;
 create function tw_identity.data_staff_role(uuid,uuid,uuid) returns text language sql stable as $$ select role_name from public.roles where org_id=$1 and group_id=$2 and actor=$3 $$;
 create function tw_identity.require_data_intake() returns void language plpgsql as $$begin return; end$$;
 create function tw_identity.group_directory_summary(uuid,uuid,uuid) returns jsonb language sql stable as $$
 select jsonb_build_object('revision',revision,'status',status,'myRole',tw_identity.data_staff_role($1,$2,$3)) from tw_identity.groups where org_id=$1 and id=$2 $$;
 create function tw_identity.require_data_processing() returns void language plpgsql as $$begin return; end$$;
 create function tw_identity.group_directory_lock(uuid,uuid) returns void language plpgsql as $$begin return; end$$;
 create function tw_identity.configured_destination_accepts_new_files(uuid) returns boolean language sql as $$select true$$;
 create function tw_identity.runtime_destination_registered(uuid) returns boolean language sql as $$select true$$;
 `+functions('c3-group-intake','native_applicant_eligible')
 +functions('d1-data-intake','publish_data_rules','data_rule_for_applicant','data_form','validate_data_values',
    'data_submission_projection','data_create_draft','data_my_submission','data_my_list','data_draft_command')
 +functions('d1-data-processing','data_repeat_check','data_intake_control','data_set_intake','data_case_public_history','data_case_state','data_staff_list','data_my_history','data_staff_command')
 +functions('d2-approval-output-foundation','validate_approval_output_slots','guard_approval_output_rule')
 +functions('d2-output-staging','destination_charged_bytes','output_case_context','create_output_draft')
 +functions('d2-output-release','lock_output_draft','output_ready_for_release','guard_output_release_insert','approve_and_release_output','guard_approval_output_decision')
 +functions('d2-output-visibility','released_output_scope','released_output_rows','released_output_list','staff_output_status')
 +functions('d2-released-output-page','released_output_page')
 +functions('d2-staff-output-readiness','staff_output_readiness')
 +functions('d2-staff-output-page','staff_output_page')
 +functions('d2-output-command','service_output_command','data_staff_detail')
 +`create trigger approval_output_rule_immutable before insert or update or delete on tw_identity.approval_output_rule_versions for each row execute function tw_identity.guard_approval_output_rule();
 create trigger validate_output_release_insert before insert on tw_identity.approval_output_releases for each row execute function tw_identity.guard_output_release_insert();
 create trigger approval_output_release_boundary before insert or update on tw_identity.data_case_workflow for each row execute function tw_identity.guard_approval_output_decision();`);
 await db.exec(source('d2-output-acknowledgment'));
 await db.exec(source('d2-approval-rule-publication'));
 await db.exec(readFileSync(new URL('../docs/sql/d1-received-pages.sql',import.meta.url),'utf8'));
 await db.exec(source('d2-received-closure'));
 for(const file of ['d1-applicant-pages','d1-repeat-status']){
  await db.exec(readFileSync(new URL('../docs/sql/'+file+'.sql',import.meta.url),'utf8'));
 }
 await query("insert into roles values($1,$2,$3,'Owner'),($4,$2,$3,'Manager')",[owner,org,group,manager]);
 await query('insert into roles values($1,$2,$3,\'Approver\'),($4,$2,$3,\'Processor\')',[approver,org,group,processor]);
 await query("insert into tw_identity.principals values($1,'active')",[applicant]);
 await query("insert into tw_identity.identities values($1,'native_tala','talaworks://auth',$1::uuid::text,'active')",[applicant]);
 await query('insert into tw_identity.organizations values($1)',[org]);
 await query("insert into tw_identity.groups(org_id,id,status,name,owner_id) values($1,$2,'paused','Document requests',$3)",[org,group,owner]);
 await query('insert into tw_identity.group_intake_settings values($1,$2,$4,$3)',[org,group,JSON.stringify([{id:field,label:'Request',type:'short_text',required:false}]),'Fixture instructions']);
 await query('insert into tw_identity.attachment_destinations values($1,$2,$3,$4)',[destination,org,group,Math.max(1000,documentCount*120)]);
 const slots=[{slotId:slot,label:'Decision letter',minFiles:1,maxFiles:documentCount,maxBytes:1000,allowedMimeTypes:['application/pdf']}];
 const run=(actor,sql,args=[],authenticated=false)=>db.transaction(async tx=>{
  await tx.query("select set_config('fixture.actor',$1,true)",[actor]);
  if(authenticated)await tx.exec('set local role authenticated');
  return (await tx.query(sql,args)).rows[0].v;
 });
 const ruleSettings=(who=owner)=>run(who,'select public.tw_d2_approval_rules($1,$2) v',[org,group],true);
 const publish=(who,p)=>run(who,'select public.tw_d2_publish_approval_rules($1,$2,$3,$4,$5,$6,$7,$8,$9) v',
  [org,group,p.p_revision,p.p_repeat,p.p_policy,p.p_destination,JSON.stringify(p.p_slots),p.p_ack,p.p_confirm],true);
 const control=(who=owner)=>run(who,'select tw_identity.data_intake_control($1,$2) v',[org,group],true);
 const transition=(who,revision,command,confirm)=>run(who,'select tw_identity.data_set_intake($1,$2,$3,$4,$5) v',[org,group,revision,command,confirm],true);
 const form=()=>run(applicant,'select tw_identity.data_form($1,$2) v',[org,group],true);
 const mine=(who=applicant)=>run(who,'select tw_identity.data_my_submission($1) v',[id],true);
 async function createDraft(version,key=randomUUID()){
  const record=await run(applicant,'select tw_identity.data_create_draft($1,$2,$3,$4) v',[org,group,version,key],true);
  id=record.submissionId;
  return record;
 }
 async function draftCommand(command,revision,values=null){
  const record=await run(applicant,'select tw_identity.data_draft_command($1,$2,$3,$4) v',
   [id,revision,command,values===null?null:JSON.stringify(values)],true);
  receipt=record.receiptId;
  return record;
 }
 async function submit(){
  const draft=await createDraft((await form()).version);
  const saved=await draftCommand('save',draft.revision,{[field]:'Application for review'});
  return draftCommand('submit',saved.revision);
 }
 if(required!==null){
  await publish(owner,{p_revision:1,p_repeat:'after_closure',p_policy:'required_files',p_destination:destination,p_slots:slots,p_ack:required,p_confirm:true});
  await transition(owner,2,'open',true);
  await submit();
 }
 const repeat=(who=applicant)=>run(who,'select public.tw_d1_my_repeat_status($1,$2) v',[org,group],true);
 const queue=(who=approver,paged=true,after=null,scope=org)=>run(who,
  'select public.tw_d2_received_closure($1,$2,$3) v',[scope,after,paged],true);
 const detail=()=>run(approver,'select tw_identity.data_staff_detail($1,$2,$3) v',[org,group,id]);
 const staff=(command,revision,reason='Reviewed')=>run(approver,'select tw_identity.data_staff_command($1,$2,$3,$4,$5,$6) v',[org,group,id,revision,command,reason]);
 const outputs=(actor=approver,command)=>command?run(actor,'select tw_identity.service_output_command($1,$2) v',[id,JSON.stringify(command)]):run(actor,'select tw_identity.staff_output_status($1) v',[id]);
 const released=(actor=applicant)=>run(actor,'select tw_identity.released_output_list($1) v',[id]);
 const history=()=>run(applicant,'select tw_identity.data_my_history($1) v',[id]);
 const acknowledge=(actor,release,ref=receipt,confirm=true)=>run(actor,'select public.tw_d2_acknowledge_output($1,$2,$3,$4) v',[id,release,ref,confirm],true);
 async function stage(){
  const caseRevision=(await detail()).submission.revision;
  const {draftId,slots:published}=await outputs(processor,{kind:'create',caseRevision});
  await query("insert into tw_identity.approval_output_reservations(draft_id,destination_id,slot_id,expected_bytes,expected_mime,attachment_id,object_id,generation,committed_at) select $1,$2,$3,120,'application/pdf',gen_random_uuid(),gen_random_uuid(),'v1',now() from generate_series(1,$4::int)",[draftId,destination,published[0].slotId,documentCount]);
  await query('update tw_identity.approval_output_drafts set revision=2 where id=$1',[draftId]);
  return {kind:'approve_release',caseRevision,revision:2,draftId,reason:'Approved request',confirm:true};
 }

 async function listen(enabled=true,closure=false,repeatEnabled=false){
  const ownerToken="fixture-owner-editor-only";
  const staffToken='fixture-approver-token-only',applicantToken='fixture-applicant-token-only';
  const actor=token=>{
   if(token===ownerToken)return owner;
   if(token===staffToken)return approver;
   if(token===applicantToken)return applicant;
   throw Error('Unknown fixture actor');
  };
  const gateway={verify:actor,verifiedTransferActor:token=>({principalId:actor(token)}),
   rpc:async(name,token,p)=>{
    const who=actor(token);
    if(name==='tw_d2_received_closure')return queue(who,p.p_paged,p.p_after,p.p_org);
    if(name==='tw_d1_received_page')return run(who,'select public.tw_d1_received_page($1,$2) v',[p.p_org,p.p_after],true);
    if(name==='tw_d1_received')return run(who,'select tw_identity.data_staff_list($1) v',[p.p_org]);
    if(name==='tw_d1_intake_control'||name==='tw_d1_set_intake'){
     assert.equal(p.p_org,org);assert.equal(p.p_group,group);
     return name==='tw_d1_intake_control'?control(who):transition(who,p.p_revision,p.p_command,p.p_confirm);
    }
    if(name==='tw_d2_approval_rules'||name==='tw_d2_publish_approval_rules'){
     assert.equal(p.p_org,org);assert.equal(p.p_group,group);
     return name==='tw_d2_approval_rules'?ruleSettings(who):publish(who,p);
    }
    if(who===applicant){
     if(name==='tw_d1_my_repeat_status'||name==='tw_d1_my_activity'){
      assert.equal(p.p_org,org);assert.equal(p.p_group,group);
      return name==='tw_d1_my_repeat_status'?repeat(who):
       run(who,'select public.tw_d1_my_activity($1,$2) v',[org,group],true);
     }
     if(name==='tw_d1_my_list')return run(who,'select tw_identity.data_my_list() v',[],true);
     if(name==='tw_d1_data_form'||name==='tw_d1_create_draft'){
      assert.equal(p.p_org,org);assert.equal(p.p_group,group);
      return name==='tw_d1_data_form'?form():createDraft(p.p_version,p.p_key);
     }
    }
    assert.equal(p.p_id,id);
    if(name==='tw_d2_acknowledge_output')return acknowledge(who,p.p_release,p.p_receipt,p.p_confirm);
    if(who===applicant){
     if(name==='tw_d1_my_history')return history();
     if(name==='tw_d1_my_submission')return mine();
     if(name==='tw_d1_draft_command')return draftCommand(p.p_command,p.p_revision,p.p_values);
    }
    assert.equal(who,approver);assert.equal(p.p_org,org);assert.equal(p.p_group,group);
    if(name==='tw_d1_staff_detail')return detail();
    if(name==='tw_d1_staff_command')return staff(p.p_command,p.p_revision,p.p_reason);
    throw Error('Unexpected RPC');
   }};
  const files={
   async staffOutputPage(verify,r){
    assert.equal(r.submissionId,id);
    const who=(await verify()).principalId;
    const revision=r.discover?(await outputs(who)).revision:r.revision;
    return run(who,'select tw_identity.staff_output_page($1,$2,$3,$4,$5) v',[id,r.caseRevision,revision,r.after,r.limit]);
   },
   async staffOutputCommand(verify,submission,expected,command){
    assert.equal(submission,id);assert.equal(expected,command.caseRevision);
    const {submissionId,caseRevision,draftId,revision,released}=await outputs((await verify()).principalId,command);
    return {kind:command.kind,submissionId,caseRevision,draftId,revision,released};
   },
   async outputManagement(verify,submission,command){assert.equal(submission,id);return outputs((await verify()).principalId,command);},
   async outputPage(verify,submission,after,limit){
    assert.equal(submission,id);
    return run((await verify()).principalId,'select tw_identity.released_output_page($1,$2,$3) v',[submission,after,limit]);
   },
   async outputList(verify,submission){assert.equal(submission,id);return released((await verify()).principalId);},
   async outputDownload(){throw Error('No private file in this fixture');}
  };
  const config={applicantPagesEnabled:repeatEnabled,repeatStatusEnabled:repeatEnabled,receivedClosureEnabled:closure,receivedPagesEnabled:closure,approvalRulePublicationEnabled:enabled,groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true};
  const server=createApp(config,
   async()=>{throw Error('External request');},files,undefined,{gateway});
  await new Promise((ok,fail)=>server.once('error',fail).listen(0,'127.0.0.1',ok));
  const origin='http://127.0.0.1:'+server.address().port;
  config.allowedOrigin=origin;
  return {origin,ownerToken,staffToken,applicantToken,stop:()=>new Promise(resolve=>{server.close(resolve);server.closeAllConnections();})};
 }
 return {db,org,group,field,get id(){return id;},get receipt(){return receipt;},form,mine,createDraft,draftCommand,owner,manager,destination,slots,ruleSettings,publish,control,transition,submit,applicant,approver,processor,other,query,scalar,queue,repeat,detail,staff,outputs,released,history,acknowledge,stage,listen,close:()=>db.close()};
}

if(import.meta.main){
 for(const required of [true,false]){
  const count=required?101:1;
  const f=await approvalFixture(required,count);
  try{
   assert.equal(await f.scalar("select has_function_privilege('anon','public.tw_d2_acknowledge_output(uuid,uuid,uuid,boolean)','execute') v"),false);
   assert.equal(await f.scalar("select has_table_privilege('authenticated','tw_identity.output_receipts','select,insert,update,delete') v"),false);
   assert.equal(await f.scalar("select has_function_privilege('anon','public.tw_d2_received_closure(uuid,uuid,boolean)','execute') v"),false);
   for(const who of [f.applicant,f.other])await assert.rejects(f.queue(who),/Access denied/);
   await assert.rejects(f.queue(f.approver,true,null,randomUUID()),/Access denied/);
   await assert.rejects(f.queue(f.approver,true,randomUUID()),/Refresh received list/);
   await assert.rejects(f.queue(f.approver,false,f.id),/Invalid received boundary/);
   const initial=await f.queue();
   assert.equal(initial.items[0].state,'received');
   assert.equal('closureStatus' in initial.items[0],false);
   assert.equal((await f.history()).workflow.state,'received');
   await f.staff('start_review',3);
   const command=await f.stage();
   assert.deepEqual((await f.released()).items,[]);
   await assert.rejects(f.staff('approve',4),/Access denied/);
   await assert.rejects(f.outputs(f.processor,command),/Approval denied/);
   await assert.rejects(f.outputs(f.approver,{...command,revision:1}),/revision conflict/);
   await assert.rejects(f.outputs(f.approver,{...command,reason:' '}),/Reason required/);
   assert.equal(await f.scalar('select count(*)::int v from tw_identity.output_receipts'),0);
   await f.query('update tw_identity.approval_output_reservations set committed_at=null');
   await assert.rejects(f.outputs(f.approver,command),/Output not ready/);
   await f.query('update tw_identity.approval_output_reservations set committed_at=now()');
   const result=await f.outputs(f.approver,command);
   assert.ok(result.released);
   await assert.rejects(f.outputs(f.approver,command),/immutable/);
   assert.equal((await f.released()).items.length,count);
   const {workflow}=await f.history();
   assert.equal(workflow.decision,'approved');
   const row={...initial.items[0],state:'approved',closureStatus:required?'awaiting_confirmation':'not_required'};
   for(const who of [f.owner,f.approver,f.processor]){
    assert.deepEqual(await f.queue(who),{items:[row],nextAfter:null});
    assert.deepEqual(await f.queue(who,false),{items:[row]});
   }
   if(required){
    const {releaseId,acknowledgedAt}=workflow.outputReceipt;
    assert.equal(acknowledgedAt,null);
    await assert.rejects(f.staff('close',5),/acknowledgment pending/);
    for(const actor of [f.other,f.approver,f.processor])await assert.rejects(f.acknowledge(actor,releaseId),/Access denied/);
    await assert.rejects(f.acknowledge(f.applicant,releaseId,randomUUID()),/Access denied/);
    await assert.rejects(f.acknowledge(f.applicant,randomUUID()),/Release unavailable/);
    await assert.rejects(f.acknowledge(f.applicant,releaseId,f.receipt,false),/Confirmation required/);
    await f.query('update tw_identity.data_intake_gate set approval_output_downloads_enabled=false');
    await assert.rejects(f.acknowledge(f.applicant,releaseId),/downloads unavailable/);
    await f.query('update tw_identity.data_intake_gate set approval_output_downloads_enabled=true');
    assert.equal(workflow.outputReceipt.documentCount,count);
    // Simulate a partial projection in the isolated fixture. The production
    // freeze triggers intentionally do not run in this disposable database.
    const first=(await f.released()).items[0].attachmentId;
    await f.query('update tw_identity.approval_output_reservations set generation=null where attachment_id=$1',[first]);
    assert.equal((await f.released()).items.length,count-1);
    await assert.rejects(f.acknowledge(f.applicant,releaseId),/Release unavailable/);
    await f.query("update tw_identity.approval_output_reservations set generation='v1' where attachment_id=$1",[first]);
    const availability=value=>f.query('create or replace function tw_identity.runtime_destination_registered(uuid) returns boolean language sql as $$select '+value+'$$');
    await availability('false');
    await assert.rejects(f.acknowledge(f.applicant,releaseId),/Release unavailable/);
    assert.equal((await f.history()).workflow.outputReceipt.acknowledgedAt,null);
    assert.equal(await f.scalar("select count(*)::int v from tw_identity.audit where event='output_acknowledged'"),0);
    await availability('true');
    const ack=await f.acknowledge(f.applicant,releaseId);
    assert.ok(ack.workflow.outputReceipt.acknowledgedAt);
    assert.deepEqual((await f.queue()).items,[{...row,closureStatus:'confirmed'}]);
    await availability('false');
    assert.deepEqual(await f.acknowledge(f.applicant,releaseId),ack);
    assert.equal(await f.scalar("select count(*)::int v from tw_identity.audit where event='output_acknowledged'"),1);
   }else{
    assert.equal(workflow.outputReceipt,undefined);
    await assert.rejects(f.acknowledge(f.applicant,randomUUID()),/Release unavailable/);
   }
   const beforeClose=await f.repeat();
   assert.equal(beforeClose.openCount,1);
   assert.equal(beforeClose.openApplication.submissionId,f.id);
   assert.equal(beforeClose.openApplication.state,'approved');
   assert.deepEqual(await f.repeat(f.other),{items:[],openApplication:null,openCount:0});
   await assert.rejects(f.createDraft(1),/Repeat not currently permitted/);
   await f.staff('close',5);
   assert.deepEqual((await f.queue()).items,[{...initial.items[0],state:'closed'}]);
   await f.query('delete from roles where actor=$1',[f.processor]);
   await assert.rejects(f.queue(f.processor),/Access denied/);
   console.log('PASS private closure status, authorized groups and revocation',required);
   const closed=(await f.history()).workflow;
   assert.equal(closed.state,'closed');assert.equal(closed.decision,'approved');
   assert.deepEqual(closed.history.map(x=>x.state),['in_review','approved','closed']);
   console.log('PASS review, rollback, private release, '+(required?'owner-only acknowledgment and duplicate protection':'unconfigured receipt omitted')+', closure');
   const afterClose=await f.repeat();
   assert.equal(afterClose.openCount,0);
   assert.equal(afterClose.openApplication,null);
   assert.equal(afterClose.items[0].receiptId,f.receipt);
   const key=randomUUID(),draft=await f.createDraft(1,key);
   assert.equal(draft.status,'draft');
   assert.deepEqual(draft.values,{});
   assert.notEqual(draft.submissionId,afterClose.items[0].submissionId);
   assert.deepEqual(await f.createDraft(1,key),draft);
   await assert.rejects(f.createDraft(1),/Existing draft/);
   const resumed=await f.repeat();
   assert.equal(resumed.items.find(item=>item.status==='draft').submissionId,draft.submissionId);
   assert.equal(resumed.items.find(item=>item.status==='submitted').receiptId,afterClose.items[0].receiptId);
   assert.ok(resumed.items.every(item=>!('values' in item)&&!('creationKey' in item)));
   console.log('PASS repeat eligibility through closure and single empty draft',required);
  }finally{await f.close();}
 }
}

// Exercise the page boundary with the same timestamps, then change only
// receipt state. No submission details should be added to the queue.
if(import.meta.main){
 const f=await approvalFixture(true,1);
 try{
  await f.staff('start_review',3);
  await f.outputs(f.approver,await f.stage());
  await f.query(`insert into tw_identity.data_submissions
   (org_id,group_id,applicant_id,rule_version,creation_key,status,submitted_at,receipt_id,metadata_values)
   select $1,$2,$3,1,gen_random_uuid(),'submitted',now()+interval '1 day',gen_random_uuid(),'{"private":true}'
   from generate_series(1,100)`,[f.org,f.group,f.applicant]);
  const first=await f.queue();
  assert.equal(first.items.length,100);
  assert.equal(first.nextAfter,first.items.at(-1).submissionId);
  assert.deepEqual(first.items,(await f.queue(f.approver,false)).items);
  assert.ok(first.items.every(row=>!('closureStatus' in row)&&!('metadata_values' in row)&&!('values' in row)));
  const older=()=>f.queue(f.approver,true,first.nextAfter);
  const pending=await older();
  assert.equal(pending.nextAfter,null);
  assert.equal(pending.items.length,1);
  assert.equal(pending.items[0].submissionId,f.id);
  assert.equal(pending.items[0].closureStatus,'awaiting_confirmation');
  await f.acknowledge(f.applicant,(await f.history()).workflow.outputReceipt.releaseId);
  assert.deepEqual((await older()).items,[{...pending.items[0],closureStatus:'confirmed'}]);
  assert.deepEqual(await f.queue(),first);
  await f.query("insert into tw_identity.data_case_workflow(submission_id,state,decision) values ($1,'rejected','rejected')",[first.items[0].submissionId]);
  assert.equal((await f.queue()).items[0].closureStatus,'not_required');
  // Membership in the same organization without access to this group.
  await f.query("insert into public.roles values($1,$2,$3,'Viewer')",[f.other,f.org,randomUUID()]);
  assert.deepEqual(await f.queue(f.other),{items:[],nextAfter:null});
  await assert.rejects(f.queue(f.other,true,first.nextAfter),/Refresh received list/);
  console.log('PASS confirmation on an older page, tied dates, rejection and group isolation');
 }finally{await f.close();}
}
