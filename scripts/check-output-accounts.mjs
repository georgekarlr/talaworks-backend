// Synthetic identities only. Real HTTP requests and selected application SQL.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
import {installWorkflow,maintenance,observed} from './check-output-maintenance.mjs';
import {seedTerm} from './check-output-quota.mjs';
import {withPilotApp} from './pilot-http-fixture.mjs';

const expected={routines:41,signature:'87b5f47bcce1c0edce95ba332de78f0f'};

export {installAccounts,users,workspace,submit};

async function installAccounts(ctx){
 await installWorkflow(ctx);
 const {db,section,functions,read,sql}=ctx;
 const annual='annual-organization-access',directory='c3-group-directory';
 const intake='d1-data-intake',processing='d1-data-processing';
 const replace=(file,name)=>functions(file,name).replace('create function','create or replace function');
 const wrappers=['c2-identity',directory+'-candidate',intake+'-candidate',processing+'-candidate']
  .flatMap(file=>sql(file).split('\n').filter(line=>/^create function public\.tw_(c2_session|c3_group_directory_(detail|command)|d1_(data_form|create_draft|draft_command|my_submission|my_list|my_history|received|staff_detail|staff_command))\(/.test(line)));
 assert.equal(wrappers.length,12);
 await db.exec([
  'begin;',read('../tests/output-accounts-fixture.sql'),
  section('c2-identity','create table tw_identity.identities (','create table tw_identity.organizations ('),
  section('hosted-machine-subject-isolation-13d11a','CREATE OR REPLACE FUNCTION tw_identity.actor()','-- Registry tombstones'),
  section(annual,'CREATE TABLE tw_billing_private.seat_preferences_v1','CREATE FUNCTION tw_billing_private.annual_term_v1'),
  section(annual,'CREATE FUNCTION tw_billing_private.roster_v1','CREATE FUNCTION tw_billing_private.access_v1'),
  section('independent-storage','CREATE OR REPLACE FUNCTION tw_billing_private.annual_term_v1','CREATE OR REPLACE FUNCTION tw_billing_private.paid_managed_bytes_v3'),
  section('independent-storage','CREATE OR REPLACE FUNCTION tw_billing_private.access_v1','CREATE OR REPLACE FUNCTION tw_billing_private.annual_term_v1'),
  section(annual,'CREATE OR REPLACE FUNCTION tw_identity.member_of','CREATE OR REPLACE FUNCTION tw_identity.org_projection'),
  section(annual,'CREATE OR REPLACE FUNCTION tw_identity.native_applicant_eligible','CREATE OR REPLACE FUNCTION tw_identity.invite'),
  replace(directory,'group_directory_lock'),
  functions(directory,'group_directory_summary','group_directory_detail','group_directory_command'),
  replace(processing,'data_staff_role'),
  functions(processing,'data_staff_list','data_repeat_check'),
  functions('d2-attachment-publication','data_rule_for_applicant'),
  functions('d2-file-service','data_submission_projection'),
  functions(intake,'data_form','data_create_draft','data_my_submission','data_my_list','validate_data_values'),
  ...wrappers,
  `revoke execute on all functions in schema tw_identity,tw_billing_private,public from public;
   grant execute on function tw_identity.bootstrap(),tw_identity.group_directory_detail(uuid,uuid),
    tw_identity.group_directory_command(uuid,uuid,integer,text,uuid,text),tw_identity.data_form(uuid,uuid),
    tw_identity.data_create_draft(uuid,uuid,integer,uuid),tw_identity.data_draft_command(uuid,integer,text,jsonb),
    tw_identity.data_my_submission(uuid),tw_identity.data_my_list(),tw_identity.data_my_history(uuid),
    tw_identity.data_staff_list(uuid),tw_identity.data_staff_detail(uuid,uuid,uuid),
    tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text) to authenticated;
   grant execute on function public.tw_c2_session(),public.tw_c3_group_directory_detail(uuid,uuid),
    public.tw_c3_group_directory_command(uuid,uuid,integer,text,uuid,text),public.tw_d1_data_form(uuid,uuid),
    public.tw_d1_create_draft(uuid,uuid,integer,uuid),public.tw_d1_draft_command(uuid,integer,text,jsonb),
    public.tw_d1_my_submission(uuid),public.tw_d1_my_list(),public.tw_d1_my_history(uuid),
    public.tw_d1_received(uuid),public.tw_d1_staff_detail(uuid,uuid,uuid),
    public.tw_d1_staff_command(uuid,uuid,uuid,integer,text,text) to authenticated;
   -- Match the existing invoker wrapper grant. Its private callee remains restricted.
   grant execute on function public.tw_c2_session() to service_role;
   alter role postgres nosuperuser;commit;`
 ].join('\n'));
 await db.fork('review_accounts');
 assert.deepEqual((await ctx.query(sql('d2-output-account-preflight')))[0],expected);
}

async function users(ctx){
 const accounts={};
 for(const name of ['owner','applicant','processor','approver','outsider']){
  const a={id:randomUUID(),email:name+'@example.invalid',email_confirmed_at:new Date().toISOString(),
   session_id:randomUUID(),token:randomUUID()};
  await ctx.query('insert into auth.users(id,email,email_confirmed_at) values ($1,$2,$3)',[a.id,a.email,a.email_confirmed_at]);
  await ctx.query('insert into auth.sessions(id,user_id) values ($1,$2)',[a.session_id,a.id]);
  accounts[name]=a;
 }
 accounts.otherSession={...accounts.applicant,session_id:randomUUID(),token:randomUUID()};
 await ctx.query('insert into auth.sessions(id,user_id) values ($1,$2)',[accounts.otherSession.session_id,accounts.applicant.id]);
 return accounts;
}

async function workspace(ctx,{owner,applicant,processor,approver}){
 const {query}=ctx;
 const org=randomUUID(),group=randomUUID(),field=randomUUID();
 await query('insert into tw_identity.organizations(id,owner_id) values ($1,$2)',[org,owner.id]);
 const invoice=await seedTerm(ctx,org);
 await query('update tw_billing_private.organization_invoices set billable_members=3 where invoice_id=$1',[invoice]);
 await query("insert into tw_identity.groups(org_id,id,status,name,owner_id) values ($1,$2,'active','Records',$3)",[org,group,owner.id]);
 for(const [user,role] of [[owner,'Owner'],[processor,'Processor'],[approver,'Approver']]){
  await query("insert into tw_identity.memberships(org_id,principal_id,status) values ($1,$2,'active')",[org,user.id]);
  await query('insert into tw_identity.group_grants values ($1,$2,$3,$4)',[org,group,user.id,role]);
 }
 await query("insert into tw_identity.group_intake_settings values ($1,$2,'allowlist')",[org,group]);
 await query('insert into tw_identity.group_applicants values ($1,$2,$3)',[org,group,applicant.id]);
 await query(`insert into tw_identity.intake_rule_versions values ($1,$2,1,$3,'Describe the request','after_closure')`,
  [org,group,JSON.stringify([{id:field,type:'short_text',label:'Request',required:true}])]);
 const area='/organizations/'+org;
 return {org,group,field,form:'/data-intake/'+org+'/'+group,
  directory:area+'/group-directory/'+group,inbox:area+'/data-received'};
}

const create=()=>({ruleVersion:1,idempotencyKey:randomUUID()});
const command=(command,expectedRevision)=>({command,expectedRevision,reason:'Review decision'});

async function submit(request,{applicant,outsider,owner,processor},w){
 await request(null,w.form+'/form',401);
 await request(outsider,w.form+'/form',403);
 await request(outsider,w.form+'/drafts',403,create());
 const form=await request(applicant,w.form+'/form');
 assert.equal(form.metadataFields[0].id,w.field);
 const key=create();
 const draft=await request(applicant,w.form+'/drafts',201,key);
 assert.deepEqual(await request(applicant,w.form+'/drafts',201,key),draft);
 assert.equal(draft.status,'draft');
 const mine='/data-submissions/'+draft.submissionId,edit=mine+'/commands';
 const detail=w.inbox+'/'+w.group+'/'+draft.submissionId;
 const save={command:'save',expectedRevision:1,values:{[w.field]:'Application review'}};
 await request(owner,mine,403);
 await request(processor,detail,403);
 await request(outsider,edit,403,save);
 await request(applicant,edit,400,{command:'submit',expectedRevision:1});
 assert.equal((await request(applicant,edit,200,save)).revision,2);
 await request(applicant,edit,409,save);
 const send={command:'submit',expectedRevision:2};
 const submitted=await request(applicant,edit,200,send);
 assert.equal(submitted.revision,3);
 assert.equal(submitted.intakeMode,'data_only');
 assert.equal(submitted.status,'submitted');
 assert.match(submitted.receiptId,/^[0-9a-f-]{36}$/);
 assert.deepEqual(submitted.values,save.values);
 assert.deepEqual(await request(applicant,edit,200,send),submitted);
 await request(applicant,w.form+'/drafts',409,create());
 return {...w,mine,detail,submitted,action:detail+'/commands'};
}

async function checkScope(request,{owner,applicant,outsider,processor,approver},f){
 assert.deepEqual(await request(applicant,f.mine),f.submitted);
 assert.deepEqual((await request(applicant,'/data-submissions')).items,[f.submitted]);
 assert.deepEqual((await request(outsider,'/data-submissions')).items,[]);
 for(const user of [outsider,owner]){
  await request(user,f.mine,403);
  await request(user,f.mine+'/history',403);
 }
 for(const user of [applicant,outsider]){
  await request(user,f.inbox,403);
  await request(user,f.detail,403);
  await request(user,f.action,403,command('start_review',3));
 }
 for(const staff of [owner,processor,approver]){
  const inbox=await request(staff,f.inbox);
  assert.deepEqual(inbox.items.map(x=>x.receiptId),[f.submitted.receiptId]);
  assert.deepEqual((await request(staff,f.detail)).submission,f.submitted);
 }
 const {capabilities}=await request(owner,'/capabilities');
 assert.equal(capabilities.dataProcessing,true);
 for(const name of ['staffOutputPages','staffOutputTransfers','approvalOutputDownloads','fileLifecycle'])
  assert.equal(capabilities[name],false);
 await request(processor,f.mine+'/staff-output-pages',503);
 await request(applicant,f.mine+'/approval-outputs',503);
}

async function roles(request,{owner,applicant,processor,approver},f){
 const changeRole=async(preset)=>{
  const {group}=await request(owner,f.directory);
  return request(owner,f.directory+'/commands',200,{
   expectedRevision:group.revision,command:preset?'assign_role':'revoke_role',targetPrincipalId:approver.id,preset,
  });
 };
 await request(processor,f.action,403,command('approve',4));
 await request(applicant,f.action,403,command('approve',4));
 await changeRole();
 assert.deepEqual((await request(approver,f.inbox)).items,[]);
 await request(approver,f.detail,403);
 await request(approver,f.action,403,command('approve',4));
 await changeRole('Viewer');
 assert.deepEqual((await request(approver,f.detail)).allowedCommands,[]);
 await request(approver,f.action,403,command('approve',4));
 await changeRole('Approver');
 await request(approver,f.action,409,command('approve',3));
 assert.deepEqual((await request(approver,f.detail)).allowedCommands,['approve','reject']);
}

async function verifyEvents(ctx,f){
 const events=await ctx.query('select revision,state from tw_identity.data_case_events where submission_id=$1 order by revision',[f.submitted.submissionId]);
 assert.deepEqual(events,[{revision:4,state:'in_review'},{revision:5,state:'approved'},{revision:6,state:'closed'}]);
 assert.equal(await ctx.one("select count(*)::int v from tw_identity.audit where target_id=$1 and event='data_submission_received'",[f.submitted.submissionId]),1);
}

async function checkSecondWorkspace(ctx,request,{owner,applicant,outsider,processor,approver},first){
 // The first processor is an applicant here. A shared approver may see
 // both cases but only through their respective organization and group.
 const users={owner:outsider,applicant:processor,outsider:owner,processor:applicant,approver};
 const second=await submit(request,users,await workspace(ctx,users));
 assert.notEqual(second.submitted.receiptId,first.submitted.receiptId);
 for(const [a,b] of [[first,second],[second,first]]){
  assert.deepEqual((await request(approver,a.inbox)).items.map(i=>i.receiptId),[a.submitted.receiptId]);
  await request(approver,a.inbox+'/'+a.group+'/'+b.submitted.submissionId,403);
  await request(approver,a.inbox+'/'+b.group+'/'+b.submitted.submissionId,403);
 }
 await request(owner,second.inbox,403);
 await request(outsider,first.inbox,403);
 await request(applicant,second.mine,403);
 assert.deepEqual((await request(processor,'/data-submissions')).items,[second.submitted]);
 await request(applicant,second.action,200,command('start_review',3));
 await request(outsider,second.action,200,command('reject',4));
 const outcome=await request(processor,second.mine+'/history');
 assert.equal(outcome.workflow.decision,'rejected');
 assert.equal((await request(applicant,first.mine+'/history')).workflow.state,'received');
 return second;
}

async function startTogether(ctx,request,{processor,approver},f){
 // Both real HTTP requests must reach the organization lock before we
 // release it. An idle second client or a serial simulation fails this test.
 const {db}=ctx;
 await db.exec('begin');
 let pending;
 try{
  await ctx.query('select id from tw_identity.organizations where id=$1 for update',[f.org]);
  pending=Promise.allSettled([processor,approver].map(user=>request(user,f.action,[200,409],command('start_review',3))));
  const deadline=Date.now()+3500;
  while(!await ctx.one(`select count(*)=2 v from pg_stat_activity where datname=current_database()
    and cardinality(pg_blocking_pids(pid))>0`,[],db.peer)){
   assert.ok(Date.now()<deadline,'Both staff requests must wait for the organization row');
   await delay(10);
  }
 }finally{await db.exec('rollback');}
 const results=await pending;
 for(const result of results)if(result.status==='rejected')throw result.reason;
 const attempts=results.map(result=>result.value);
 assert.equal(attempts.filter(x=>x.error==='CONFLICT_REFRESH_AND_RETRY').length,1);
 assert.equal(attempts.find(x=>!x.error).submission.revision,4);
}

async function repeatAfterClosure(request,{applicant,processor},f){
 const draft=await request(applicant,f.form+'/drafts',201,create());
 assert.notEqual(draft.submissionId,f.submitted.submissionId);
 assert.equal(draft.status,'draft');
 const edit='/data-submissions/'+draft.submissionId+'/commands';
 const discard={command:'discard',expectedRevision:draft.revision};
 await request(processor,edit,403,discard);
 const removed=await request(applicant,edit,200,discard);
 assert.equal(removed.status,'discarded');
 assert.deepEqual(await request(applicant,edit,200,discard),removed);
 const mine=await request(applicant,'/data-submissions');
 assert.deepEqual(mine.items.map(x=>x.receiptId),[f.submitted.receiptId]);
 assert.equal((await request(applicant,f.mine+'/history')).workflow.state,'closed');
}

async function checkRevocation(ctx,request,a,f){
 const {owner,applicant,otherSession,processor}=a;
 const receipt=await request(applicant,f.mine);
 const removed=await ctx.db.query('delete from auth.sessions where id=$1 and user_id=$2',[applicant.session_id,applicant.id]);
 assert.equal(removed.rowCount,1);
 // Provider still accepts both tokens. Only one database session was removed.
 for(const path of ['/auth/session',f.mine,f.mine+'/history','/data-submissions'])
  await request(applicant,path,403);
 assert.deepEqual(await request(otherSession,f.mine),receipt);
 assert.equal((await request(otherSession,f.mine+'/history')).workflow.state,'closed');
 await ctx.query("update tw_identity.memberships set status='revoked' where org_id=$1 and principal_id=$2",[f.org,processor.id]);
 await request(processor,f.inbox,403);
 await request(processor,f.detail,403);
 assert.equal((await request(owner,f.detail)).workflow.state,'closed');
}

export async function checkAccounts(ctx){
 await installAccounts(ctx);
 const accounts=await users(ctx);
 const {owner,applicant,processor,approver}=accounts;
 await withPilotApp(Object.values(accounts),ctx.db.withAuthenticator,async request=>{
  for(const user of Object.values(accounts)){
   const session=await request(user,'/auth/session');
   assert.equal(session.principal.principalId,user.id);
   assert.equal(session.session.sessionId,user.session_id);
  }
  console.log('PASS five synthetic identities and six distinct sessions through the HTTP gateway');
  const w=await workspace(ctx,accounts);
  const f=await submit(request,accounts,w);
  console.log('PASS restricted form, draft retry, validation, stale save and single receipt on submit retry');
  await checkScope(request,accounts,f);
  const original=await request(applicant,f.mine+'/history');
  assert.equal(original.workflow.state,'received');
  const during=async()=>assert.deepEqual(await request(applicant,f.mine+'/history'),original);
  await assert.rejects(maintenance(ctx,{installed:async()=>{
   await during();
   throw Error('Simulated interruption');
  }}),/Simulated interruption/);
  assert.equal(await observed(ctx),'original');
  await checkScope(request,accounts,f);
  console.log('PASS applicant history remains readable during installation and rollback preserves account boundaries');
  await maintenance(ctx,{installed:during});
  assert.equal(await observed(ctx),'upgraded');
  assert.deepEqual((await ctx.query(ctx.sql('d2-output-account-preflight')))[0],expected);
  await checkScope(request,accounts,f);
  console.log('PASS 41 reviewed routine definitions and grants, receipt and private file controls survive upgrade');
  const second=await checkSecondWorkspace(ctx,request,accounts,f);
  console.log('PASS a second submission and rejection stay isolated with different roles across organizations');
  await startTogether(ctx,request,accounts,f);
  console.log('PASS concurrent staff requests advance the case once and return one refresh conflict');
  await roles(request,accounts,f);
  console.log('PASS revocation, viewer downgrade and approver reinstatement take effect on the same token');
  const approved=await request(approver,f.action,200,command('approve',4));
  assert.equal(approved.workflow.decision,'approved');
  await request(processor,f.action,403,command('close',5));
  const closed=await request(owner,f.action,200,command('close',5));
  assert.equal(closed.workflow.state,'closed');
  assert.equal((await request(applicant,f.mine)).receiptId,f.submitted.receiptId);
  assert.deepEqual((await request(applicant,f.mine+'/history')).workflow,closed.workflow);
  await verifyEvents(ctx,f);
  console.log('PASS approval and closure preserve the applicant receipt and exactly three workflow events');
  await repeatAfterClosure(request,accounts,f);
  console.log('PASS repeat application after closure and discard retry leave the closed case intact');
  await checkRevocation(ctx,request,accounts,f);
  assert.equal((await request(processor,second.mine+'/history')).workflow.state,'rejected');
  console.log('PASS session removal preserves the other sign-in and membership revocation is organization scoped');
  const restore=await ctx.db.checkpoint();
  await ctx.query('delete from auth.sessions where user_id=$1',[applicant.id]);
  await request(accounts.otherSession,f.mine,403);
  await restore();
  await request(applicant,f.mine,403);
  await request(processor,f.detail,403);
  assert.equal((await request(accounts.otherSession,f.mine)).receiptId,f.submitted.receiptId);
  assert.deepEqual((await request(accounts.otherSession,f.mine+'/history')).workflow,closed.workflow);
  assert.equal((await request(processor,second.mine+'/history')).workflow.decision,'rejected');
  assert.equal((await request(processor,second.mine)).receiptId,second.submitted.receiptId);
  await verifyEvents(ctx,f);
  assert.equal(await observed(ctx),'upgraded');
  console.log('PASS cold restore retains both decisions and receipts without restoring revoked access');
 },true);
}
