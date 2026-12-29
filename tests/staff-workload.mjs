import {checkStaffFeed} from './staff-feed.mjs';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';

// Use the same workflow, queue and Action Center fixture as the deadline checks.
export async function checkWorkload({db,read,query,signed,actor,staff,viewer,citizen,waiting,o,g,inbox}){
 const backup=id(),third=id();
 await db.exec(`begin;
  alter table tw_identity.audit add subject_principal_id uuid;
  insert into tw_identity.principals values('${backup}','active'),('${third}','active'),('${viewer}','active');
  insert into tw_identity.group_grants values('${o}','${g}','${backup}','Processor'),('${o}','${g}','${third}','Manager');
  create or replace function tw_identity.stage_access_v1(s tw_identity.data_submissions,a uuid) returns int language sql as $$
   select case when a='${viewer}' then 1 when a='${backup}' and s.rule_version=2 then 0 else 2 end$$;
  `+read('docs/sql/staff-workload.sql')+'commit;');
 const board=patch=>query('select tw_identity.group_dashboard_v1($1) v',[{organizationId:o,groupId:g,action:'queue',...patch}]);
 const run=async patch=>board({confirm:true,groupRevision:(await board()).revision,...patch});
 const pool=(roster,enabled=true)=>run({action:'routing',enabled,roster:roster.map(([id,capacity])=>({id,capacity}))});
 const submit=async(applicant=citizen,ver=1)=>{
  const key=id();
  await db.exec(`insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,submitted_at,receipt_id)
   values('${key}','${o}','${g}','${applicant}',${ver},'submitted',now(),gen_random_uuid());`);
  return key;
 };
 const current=key=>query('select handler v from tw_identity.group_assignments_v1 where submission_id=$1',[key]);
 const row=async key=>(await board()).cases.find(r=>r.id===key);
 await actor(viewer);
 assert.equal((await board({balance:true})).workload,undefined);
 await assert.rejects(pool([[staff,3]]));
 await actor(staff);
 assert.equal((await board()).workload.enabled,false);
 assert.equal(await current(waiting),undefined);
 await assert.rejects(pool([]));
 await assert.rejects(pool([[viewer,10]]));
 await assert.rejects(pool([[staff,1],[staff,5]]));
 await assert.rejects(pool([[staff,0]]));
 await pool([[staff,1],[backup,1]]);
 const owned=await submit(backup),second=await submit(),overflow=await submit();
 assert.equal(await current(owned),staff);
 assert.equal(await current(second),backup);
 assert.equal(await current(overflow),undefined);
 assert.equal((await row(owned)).routing,'auto');
 // One active receipt each. The larger pool share wins on a draft becoming submitted.
 await pool([[staff,2],[backup,10]]);
 const draft=id();
 await actor(citizen);
 await db.exec(`insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status)
   values('${draft}','${o}','${g}','${citizen}',1,'draft')`);
 assert.equal(await current(draft),undefined);
 await db.exec(`update tw_identity.data_submissions set status='submitted',submitted_at=now(),receipt_id=gen_random_uuid() where id='${draft}'`);
 assert.equal(await current(draft),backup);
 await db.exec(`insert into tw_identity.data_case_workflow values('${draft}','in_review',null,null)`);
 await actor(staff);
 await pool([[backup,12]]);
 assert.equal(await current(await submit(citizen,2)),undefined);
 assert.equal(await current(await submit(backup)),undefined);
 await pool([[staff,10],[backup,10],[third,10]],false);
 const manual=await submit(),review=await submit();
 await db.exec(`insert into tw_identity.group_assignments_v1 values('${o}','${g}','${manual}','${staff}',now(),1);
  insert into tw_identity.data_case_workflow values('${review}','in_review',null,null)`);
 const preview=async()=>(await board({balance:true})).workload.preview;
 const proposed=await preview();
 assert.ok(proposed.some(m=>m.id===overflow));
 assert.ok(!proposed.some(m=>[manual,review].includes(m.id)));
 assert.equal(await current(overflow),undefined);
 await assert.rejects(run({action:'balance',moves:proposed.map(m=>({...m,to:viewer}))}));
 await db.exec(`update tw_identity.data_submissions set revision=revision+1 where id='${overflow}'`);
 await assert.rejects(run({action:'balance',moves:proposed}));
 await run({action:'balance',moves:await preview()});
 assert.ok(await current(overflow));
 assert.equal(await current(manual),staff);
 assert.equal((await row(overflow)).routing,'balance');
 await pool([[third,20]],false);
 const redirect=await preview();
 assert.ok(redirect.some(x=>x.from&&x.to===third));
 assert.ok(!redirect.some(x=>[manual,draft].includes(x.id)));
 const today=(await board()).workload.today;
 const cover={action:'cover',staff,backup,starts:today,ends:today};
 await assert.rejects(run({...cover,backup:staff}));
 await assert.rejects(run({...cover,backup:viewer}));
 await pool([[staff,100]]);
 await run(cover);
 assert.equal(await current(await submit()),undefined);
 await assert.rejects(run({...cover,staff:backup,backup:third}));
 assert.equal((await row(manual)).cover,backup);
 assert.equal((await row(owned)).cover,null);
 assert.equal((await row(manual)).handler,staff);
 assert.ok(!(await board({bucket:'mine'})).cases.some(x=>x.id===manual));
 await actor(backup);
 assert.ok((await board({bucket:'mine'})).cases.some(x=>x.id===manual));
 assert.ok((await inbox()).items.some(n=>n.kind==='delegated'&&n.submissionId===manual));
 await actor(staff);
 await db.exec(`update tw_identity.principals set state='disabled' where id='${backup}'`);
 assert.equal((await row(manual)).cover,null);
 await db.exec(`update tw_identity.principals set state='active' where id='${backup}';
  update tw_identity.staff_cover_v1 set starts=starts-1,ends=ends-1`);
 assert.equal((await row(manual)).cover,null);
 await actor(third);
 await run(cover);
 await run({action:'end_cover',staff,backup});
 assert.equal((await row(manual)).cover,null);
 assert.equal(await current(manual),staff);
 await actor(staff);
 await pool([],false);

 // Exercise two separate receipts and a stage that needs no staff decision.
 const first=id(),secondStage=id(),end=id(),entry=id(),next=id(),finish=id();
 const form=(id,stage,title,fallback,outcome)=>({id,stage,title,fallback,rules:[],items:[],outcome});
 const definition={format:'ordered-v1',forms:[
  form(entry,first,'Application',next,{checkpoint:true,role:'standard'}),
  form(next,secondStage,'Inspection',finish,{checkpoint:true,role:'standard'}),
  form(finish,end,'Acknowledgment','review',{role:'information'})
 ]};
 await db.exec(`begin;
  create table tw_identity.stage_limits_v1(org_id uuid,group_id uuid,principal_id uuid,stage_id uuid,permission text);
  update tw_identity.intake_rule_versions set interactive_definition='${JSON.stringify(definition)}' where version=2;
 `+read('docs/sql/stage-routing.sql')+read('docs/sql/stage-assignees.sql')+read('docs/sql/assignment-follow-up.sql'));
 try{
  const route=(stage,members,version=2)=>run({action:'routing',stage,members,version});
  const refused=async(fn,code)=>{
   await db.exec('savepoint denied');
   await assert.rejects(fn,{code});
   await db.exec('rollback to denied;release savepoint denied');
  };
  await pool([[staff,100],[third,100]]);
  await actor(viewer);
  await refused(()=>route(first,[staff]),'42501');
  await actor(staff);
  await refused(()=>route(end,[staff]),'40001');
  await refused(()=>route(first,[staff],1),'40001');
  await refused(()=>route(first,[backup]),'22023');
  await refused(()=>route(first,[]),'22023');
  await refused(()=>route(first,[staff,staff]),'22023');
  await db.exec(`insert into tw_identity.stage_limits_v1 values('${o}','${g}','${third}','${first}','read')`);
  await refused(()=>route(first,[third]),'22023');
  await route(first,[staff]);
  await actor(third);
  await route(secondStage,[third]);
  const stages=(await board()).workload.stages;
  assert.deepEqual(stages.map(x=>x.mode),['review','review','information']);
  assert.deepEqual(stages[0].restricted,[third]);
  assert.deepEqual(stages[1].members,[third]);
  const send=async(previous,applicant=citizen)=>{
   const sid=id();
   await actor(applicant);
   if(previous)await db.exec(`insert into tw_identity.stage_visits_v1 values('${o}','${previous}','${sid}','${next}')`);
   await db.exec(`insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status)
    values('${sid}','${o}','${g}','${applicant}',2,'draft')`);
   assert.equal(await current(sid),undefined);
   await db.exec(`update tw_identity.data_submissions set interactive_state=tw_identity.flow_walk_v1('${JSON.stringify(definition)}',id,'{}','review',true) where id='${sid}';
    update tw_identity.data_submissions set status='submitted',submitted_at=now(),receipt_id=gen_random_uuid() where id='${sid}'`);
   await actor(staff);
   return sid;
  };
  const source=await send(),child=await send(source);
  const rename=(person,publicName)=>run({action:'routing',staff:person,publicName});
  const timeline=async(sid,who,personal)=>{
   await actor(who);
   const t=await query('select tw_identity.application_timeline_v1(s,$2,$3) v from tw_identity.data_submissions s where s.id=$1',[sid,who,personal]);
   await actor(staff);
   return t.items;
  };
  await actor(viewer);
  await refused(()=>rename(staff,'Test'),'42501');
  await actor(staff);
  await refused(()=>rename(staff,'private@example.org'),'22023');
  await refused(()=>rename(viewer,'Viewer'),'22023');
  await rename(staff,'Ana Cruz');
  await rename(third,'Mika Reyes');
  assert.equal((await board()).workload.staffNames.find(x=>x.id===staff).display,'Ana Cruz');
  const path=await timeline(child,citizen,true);
  assert.deepEqual(path.find(x=>x.id===source).assignment,{kind:'assigned',name:'Ana Cruz'});
  assert.deepEqual(path.find(x=>x.id===child).assignment,{kind:'assigned',name:'Mika Reyes'});
  assert.equal((await timeline(child,third,false)).find(x=>x.id===child).assignment.mine,true);
  assert.ok((await timeline(child,backup,false)).every(x=>Object.keys(x).length===1&&x.access==='none'));
  await run({...cover,backup:third});
  assert.equal((await timeline(source,citizen,true)).find(x=>x.id===source).assignment.cover,'Mika Reyes');
  await run({action:'end_cover',staff,backup:third});
  await rename(staff,'');
  const original=(await timeline(source,citizen,true)).find(x=>x.id===source).assignment;
  assert.match(original.name,/^Owner · [A-F0-9]{6}$/);
  assert.equal(original.cover,undefined);
  assert.equal(await current(source),staff);
  assert.equal(await current(child),third);
  assert.equal(await current(await send(null,staff)),undefined);
  await refused(()=>route(first,[staff,third]),'22023');
  await db.exec("delete from tw_identity.stage_limits_v1");
  await route(first,[staff,third]);
  assert.equal(await current(await send(null,staff)),third);
  await route(first,[staff]);
  await run(cover);
  assert.equal(await current(await send()),undefined);
  await run({action:'end_cover',staff,backup});
  await pool([[staff,1],[third,100]]);
  const full=await send();
  assert.equal(await current(full),undefined);
  assert.deepEqual((await timeline(full,citizen,true))[0].assignment,{kind:'unassigned'});
  assert.ok(!(await preview()).some(m=>m.id===full));
  await pool([[third,100]]);
  assert.equal(await current(await send()),undefined);
  await route(first,null);
  assert.equal((await board()).workload.stages[0].members,null);
  assert.equal(await current(await send()),third);
  assert.equal(await current(source),staff);
  // This fixture has no intake eligibility directory for the next-stage reminder.
  await db.exec(`create or replace function tw_identity.notice_next_v1(s tw_identity.data_submissions) returns boolean language sql stable as $$select false$$`);
  // Cover disabled routing, starting a review, active work and stale proposals.
  await pool([],false);
  const claim=await submit(),old=await submit(),unowned=await submit(),legacy=await submit();
  // Recreate an unassigned review from before automatic claiming existed.
  await db.exec(`alter table tw_identity.data_case_events disable trigger claim_on_review_v1;
   insert into tw_identity.data_case_workflow values('${legacy}','in_review',null,null);
   insert into tw_identity.data_case_events(submission_id,revision,actor_id,state,reason) values('${legacy}',2,'${third}','in_review','');
   alter table tw_identity.data_case_events enable trigger claim_on_review_v1;`);
  const task=async id=>(await board({submissionId:id})).cases[0];
  const start=async id=>query('select tw_identity.data_staff_command($1,$2,$3,(select revision from tw_identity.data_submissions where id=$3),$4,$5) v',[o,g,id,'start_review','']);
  const pending=async()=>(await board({pendingOnly:true})).workload.pendingPreview;
  const apply=moves=>run({action:'balance',pendingOnly:true,moves});
  const alerts=async()=> (await inbox({audience:{role:'staff',organizationId:o,assignmentAlerts:true},filter:'action'})).items.filter(x=>x.kind==='unassigned');
  assert.equal((await task(claim)).assignmentReason,'Auto-assignment is off');
  assert.deepEqual(await pending(),[]);
  assert.deepEqual(await alerts(),[]);
  await start(claim);
  assert.equal(await current(claim),staff);
  assert.match((await board({submissionId:claim})).history[0].reason,/review started/);
  await start(source);
  assert.equal(await current(source),staff);
  await pool([[staff,1]]);
  const blocked=await submit();
  assert.equal((await task(blocked)).assignmentReason,'Available staff are at capacity');
  assert.ok((await alerts()).some(x=>x.submissionId===blocked&&x.action==='assign'));
  assert.ok(!(await inbox({audience:{role:'staff',organizationId:o}})).items.some(x=>x.kind==='unassigned'));
  await actor(viewer);
  assert.deepEqual(await alerts(),[]);
  await actor(backup);
  assert.deepEqual(await alerts(),[]);
  await refused(()=>apply([]),'42501');
  await actor(staff);
  await pool([[third,100],[staff,100]]);
  assert.equal((await task(blocked)).assignmentReason,'Eligible staff now available');
  const moves=await pending();
  assert.ok(moves.some(m=>m.id===legacy&&m.to===third));
  assert.ok(moves.length&&moves.every(m=>m.from===null&&m.sequence===0));
  assert.ok(moves.some(m=>m.id===old)&&moves.some(m=>m.id===unowned));
  assert.ok(!moves.some(m=>[source,claim,manual,review].includes(m.id)));
  await refused(()=>apply(moves.map(m=>({...m,to:viewer}))),'40001');
  await actor(third);
  await start(unowned);
  await actor(staff);
  await refused(()=>apply(moves),'40001');
  assert.equal(await current(old),undefined);
  await apply(await pending());
  assert.ok(await current(old));
  assert.equal(await current(legacy),third);
  assert.equal(await current(unowned),third);
  assert.equal(await current(claim),staff);
  assert.equal(await current(review),undefined);
  assert.ok(!(await alerts()).some(x=>x.submissionId===blocked));
  // Profile identity and disclosure are organization-local, including on earlier receipts.
  await db.exec(`
   alter table tw_identity.organizations add column owner_id uuid default '${staff}';
   create table tw_identity.memberships(org_id uuid,principal_id uuid,status text,primary key(org_id,principal_id));
   insert into tw_identity.memberships select org_id,principal_id,'active' from tw_identity.group_grants where group_id='${g}';
   create function tw_identity.require_owner(uuid,uuid) returns void language plpgsql as $$
    begin if not exists(select from tw_identity.organizations where id=$1 and owner_id=$2) then raise exception 'Denied' using errcode='42501';end if;end $$;
   create function tw_identity.org_projection(p_org uuid,p_actor uuid) returns jsonb language sql as $$
    select jsonb_build_object('displayName',u.email,'email',u.email)
     from tw_identity.memberships m join auth.users u on u.id=m.principal_id where m.org_id=p_org and m.principal_id=p_actor
   $$;
   create function tw_identity.group_directory_detail(p_org uuid,p_group uuid) returns jsonb language sql as $$
    select jsonb_build_array(jsonb_agg(jsonb_build_object('displayName',u.email,'preset',r.preset)),
     jsonb_agg(jsonb_build_object('displayName',u.email) order by m.principal_id))
    from tw_identity.memberships m join auth.users u on u.id=m.principal_id join tw_identity.group_grants r using(org_id,principal_id)
     where m.org_id=p_org and r.group_id=p_group
   $$;
  `+read('docs/sql/organization-staff-profiles.sql'));
  const profile=(who,patch={})=>query('select public.tw_organization_staff_v1($1) v',[{organizationId:o,action:'read',staff:who,...patch}]);
  const details={fullName:'Ana Torres',department:'Licensing',position:'Permit officer',email:'ana@example.test',employeeId:'EMP-17',showName:false,showId:false,showEmail:false};
  const save={action:'save',confirm:true,details,revision:0};
  const identity=async(who,personal)=>(await timeline(source,who,personal)).find(x=>x.id===source).assignment;
  assert.equal((await profile(staff)).details,null);
  await refused(()=>profile(citizen,save),'42501');
  await refused(()=>profile(staff,{...save,organizationId:id()}),'42501');
  await refused(()=>profile(staff,{...save,confirm:false}),'22023');
  await refused(()=>profile(staff,{...save,details:{...details,city:'private'}}),'22023');
  await actor(third);
  await refused(()=>profile(staff),'42501');
  await refused(()=>profile(third,save),'42501');
  assert.equal((await profile(third)).canEdit,false);
  await actor(staff);
  assert.equal((await profile(staff,save)).revision,1);
  await refused(()=>profile(staff,save),'40001');
  await refused(()=>profile(third,save),'23505');
  assert.equal(await query('select tw_identity.org_projection($1,$2)->>\'displayName\' v',[o,staff]),details.fullName);
  assert.equal((await query('select tw_identity.group_directory_detail($1,$2) v',[o,g]))[0][0].displayName,details.fullName);
  const outside=await identity(citizen,true);
  assert.match(outside.name,/^Staff · [A-F0-9]{6}$/);
  assert.deepEqual(outside.details,{position:'Permit officer',department:'Licensing'});
  assert.deepEqual(await identity(citizen,false),outside);
  const inside=await identity(third,false);
  assert.equal(inside.name,details.fullName);
  assert.deepEqual(inside.details,{...outside.details,role:'Owner',employeeId:'EMP-17',email:details.email});
  await profile(staff,{...save,revision:1,details:{...details,showName:true,showId:true}});
  const shown=await identity(citizen,true);
  assert.equal(shown.name,details.fullName);
  assert.deepEqual(shown.details,{...outside.details,employeeId:'EMP-17'});
  await rename(staff,'Permit Desk');
  assert.equal((await identity(citizen,true)).name,'Permit Desk');
  assert.equal((await identity(third,false)).name,details.fullName);
  await profile(third,{...save,details:{...details,fullName:'Mika Reyes',employeeId:'EMP-18',showEmail:true,email:'office@example.test'}});
  await run({...cover,backup:third});
  const covering=await identity(citizen,true);
  assert.equal(covering.coverDetails.email,'office@example.test');
  assert.equal(covering.coverDetails.employeeId,undefined);
  assert.equal((await identity(third,false)).coverDetails.employeeId,'EMP-18');
  // Exercise the production history boundaries with the test directory and workflow.
  await db.exec(`
   create function tw_identity.author_fixture(sid uuid) returns jsonb language sql stable as $$
    select jsonb_build_object('history',jsonb_agg(jsonb_build_object('state',state,'reason',reason,'createdAt',created_at) order by revision))
    from tw_identity.data_case_events where submission_id=sid
   $$;
   create function tw_identity.data_my_history(p_id uuid) returns jsonb language plpgsql stable as $$
    begin
     if not exists(select from tw_identity.data_submissions where id=p_id and applicant_id=tw_identity.actor()) then
      raise exception 'Denied' using errcode='42501';end if;
     return jsonb_build_object('submissionId',p_id,'workflow',tw_identity.author_fixture(p_id));
    end $$;
   create function public.tw_d1_my_history(p_id uuid) returns jsonb language sql as $$select tw_identity.data_my_history(p_id)$$;
   create or replace function tw_identity.data_staff_detail(o uuid,g uuid,sid uuid) returns jsonb language plpgsql as $$
   declare r tw_identity.data_submissions;st jsonb;
   begin
    select * into strict r from tw_identity.data_submissions where id=sid and org_id=o and group_id=g;
    st:=tw_identity.author_fixture(sid);
    return jsonb_build_object('workflow',st,'allowedCommands','[]'::jsonb);
   end $$;
  `+read('docs/sql/receipt-authors.sql'));
  const messages=async()=> (await query('select tw_identity.case_activity_v1($1) v',[{
    action:'read',organizationId:o,groupId:g,submissionId:source
  }])).messages;
  const myHistory=()=>query('select public.tw_d1_my_history($1) v',[source]);
  await db.exec(`
   insert into tw_identity.case_messages_v1(org_id,submission_id,author_id,audience,body,request_id) values
    ('${o}','${source}','${third}','staff','Staff reply',gen_random_uuid()),
    ('${o}','${source}','${staff}','correction','Correction requested',gen_random_uuid()),
    ('${o}','${source}','${citizen}','corrected','Citizen reply',gen_random_uuid());
   insert into tw_identity.data_case_events(submission_id,revision,actor_id,state,reason) values
    ('${source}',101,'${third}','rejected','Missing information'),
    ('${source}',102,'${third}','closed','Closed automatically after rejection.');
  `);
  await db.exec(`
   alter table tw_identity.audit add created_at timestamptz default now(),add id bigint generated always as identity;
   alter table tw_identity.approval_output_releases add released_by uuid;
   create table tw_identity.appointment_events_v1(submission_id uuid,seq int,actor_id uuid);
  `+read('docs/sql/notification-staff.sql'));
  await db.exec(`
   create table tw_identity.citizen_profiles_v1(principal_id uuid primary key,personal jsonb,businesses jsonb,
     revision int default 0,updated_at timestamptz);
   create function tw_identity.valid_profile_v1(jsonb,boolean) returns boolean language sql as $$select true$$;
   create function tw_identity.data_staff_list(p_org uuid) returns jsonb language sql as $$
    select jsonb_agg(jsonb_build_object('groupName',q.name,'receiptId',q.receipt_id)) from
      (select s.id,s.receipt_id,'Group' name from tw_identity.data_submissions s where org_id=p_org and status='submitted') q
   $$;
  `+read('docs/sql/applicant-identity.sql')+read('docs/sql/task-staff-labels.sql'));
  const applicant=patch=>query('select public.tw_citizen_profile_v1($1) v',[patch]);
  const setName=(revision,shareName,fullName='Kai Santos')=>applicant({action:'save',revision,shareName,personal:{fullName,email:'hidden@example.test'},businesses:[]});
  const applicantLabel=()=>query('select tw_identity.applicant_label_v1($1) v',[source]);
  await actor(citizen);
  await setName(0,false);
  const code=await applicantLabel();
  assert.match(code,/^[A-F0-9]{10}$/);
  assert.equal((await applicant({action:'read',includeSharing:true})).shareName,false);
  await refused(()=>setName(0,true),'40001');
  await setName(1,true);
  assert.equal((await applicant({action:'read'})).shareName,undefined);
  const shared='Kai Santos · '+code;
  assert.equal(await applicantLabel(),shared);
  await actor(staff);
  await db.exec(`insert into auth.users(id,email) values('${third}','private-login@example.test'),('${backup}','other-login@example.test')`);
  const assignment=await board({submissionId:source});
  const assigned=assignment.cases[0];
  assert.equal(assigned.applicant,shared);
  assert.match(assigned.handlerName,/^Ana Torres · [0-9A-F]{6}$/);
  assert.match(assigned.coverName,/^Mika Reyes · [0-9A-F]{6}$/);
  assert.equal(assignment.candidates.find(c=>c.id===third)?.name,assigned.coverName);
  assert.ok(!assignment.candidates.some(c=>c.id===backup));
  assert.doesNotMatch(JSON.stringify(assignment),/@|private-login|EMP-1/);
  const firstChange=assignment.history.at(-1);
  assert.equal(firstChange.toName,assigned.handlerName);
  assert.equal(firstChange.fromName,null);
  assert.equal(firstChange.actorName,assigned.handlerName);
  await actor(viewer);
  const restricted=await board({submissionId:source});
  assert.deepEqual(restricted.history,[]);
  assert.deepEqual(restricted.candidates,[]);
  await actor(backup);
  await refused(()=>board({submissionId:source}),'42501');
  const own=await board({submissionId:owned});
  assert.equal(own.cases[0].handlerName,'Permit Desk');
  assert.deepEqual(own.history,[]);
  assert.deepEqual(own.candidates,[]);
  await actor(staff);
  assert.ok((await board({search:code})).cases.some(x=>x.id===source));
  assert.equal((await query('select tw_identity.data_staff_detail($1,$2,$3) v',[o,g,source])).applicant,shared);
  const notices=async audience=>{
   const items=[];
   for(let page=0;;page++){
    const batch=await inbox({audience,page});
    items.push(...batch.items);
    if(items.length>=batch.matched)return items.filter(x=>x.submissionId===source);
   }
  };
  await actor(citizen);
  const outsideNotices=await notices({role:'applicant'});
  assert.ok(outsideNotices.every(x=>!('applicant' in x)));
  const byKind=(list,k)=>list.find(x=>x.kind===k)?.staff;
  assert.equal(byKind(outsideNotices,'correction').person.name,'Permit Desk');
  assert.equal(byKind(outsideNotices,'in_review').person.name,'Permit Desk');
  assert.equal(byKind(outsideNotices,'message').person.details.email,'office@example.test');
  assert.equal(byKind(outsideNotices,'message').relation,'from');
  assert.equal(byKind(outsideNotices,'rejected').person.details.employeeId,undefined);
  assert.equal(byKind(outsideNotices,'received').relation,'covering');
  const emailIdentity=(who,n)=>query('select tw_identity.notice_staff_v1($1,$2,$3,$4,true) v',[who,source,n.kind,n.id]);
  const mailIdentity=await emailIdentity(citizen,outsideNotices.find(x=>x.kind==='message'));
  assert.equal(mailIdentity.person.details.email,undefined);
  assert.equal(mailIdentity.person.details.employeeId,undefined);
  assert.equal(mailIdentity.person.name,byKind(outsideNotices,'message').person.name);
  assert.equal(await emailIdentity(id(),outsideNotices[0]),null);
  const visible=await messages(),lookup=(list,text)=>list.find(m=>m.text===text);
  assert.equal(lookup(visible,'Staff reply').author.details.email,'office@example.test');
  assert.equal(lookup(visible,'Staff reply').author.details.employeeId,undefined);
  assert.equal(lookup(visible,'Correction requested').author.name,'Permit Desk');
  assert.equal(lookup(visible,'Citizen reply').author,null);
  const log=(await myHistory()).workflow.history;
  assert.equal(log[0].author.name,'Permit Desk');
  assert.equal(log[1].author.details.email,'office@example.test');
  assert.deepEqual(log[2].author,{kind:'system'});
  assert.equal((await query('select tw_identity.data_my_history($1) v',[source])).workflow.history[0].author,undefined);
  const events=(await timeline(source,citizen,true)).find(t=>t.id===source).events;
  assert.equal(events.find(e=>e.state==='correction').author.name,'Permit Desk');
  assert.equal(events.find(e=>e.state==='corrected').author,undefined);
  await actor(third);
  await refused(myHistory,'42501');
  const insideNotices=await notices({role:'staff',organizationId:o});
  assert.ok(insideNotices.every(x=>x.applicant===shared));
  assert.equal(byKind(insideNotices,'delegated').relation,'delegated_by');
  assert.equal(byKind(insideNotices,'delegated').person.name,'Ana Torres');
  assert.equal(byKind(insideNotices,'corrected').person.name,'Mika Reyes');
  assert.equal(byKind(insideNotices,'corrected').person.mine,true);
  const staffMail=await emailIdentity(third,insideNotices.find(x=>x.kind==='corrected'));
  assert.equal(staffMail.person.details.employeeId,undefined);
  assert.equal(staffMail.person.name,'Mika Reyes');
  // The mail runner uses the job recipient, never the interactive account.
  await db.exec(`
   update tw_identity.case_messages_v1 set sent_at=now() where submission_id='${source}';
   insert into tw_identity.notice_email_start_v1(singleton,since,verified_at) values(true,now(),now());
   insert into tw_identity.notice_settings_v1(viewer) values('${citizen}'),('${staff}') on conflict do nothing;
   insert into tw_identity.notice_email_choices_v1(viewer,topic,since) values
    ('${citizen}','applicant.messages',now()),('${staff}','staff.applications',now());
  `);
  for(const [recipient,notice,label] of [[citizen,outsideNotices.find(x=>x.kind==='message'),mailIdentity.person.name],
   [staff,(await query("select key_id as v from tw_identity.notice_feed_v1($1) where sid=$2 and kind='new'",[staff,source])),'Mika Reyes']]){
   await db.query('insert into tw_identity.notice_email_jobs_v1(viewer,notice_id) values($1,$2)',[recipient,notice.id??notice]);
   const delivery=await signed('claim');
   assert.equal(delivery.status,'sending');
   assert.equal(delivery.staff.person.name,label);
   assert.equal(delivery.applicant,recipient===staff?shared:null);
   assert.ok(!JSON.stringify(delivery).includes('hidden@example.test'));
   assert.equal(delivery.staff.person.details.email,undefined);
   assert.equal(delivery.staff.person.details.employeeId,undefined);
  }
  await actor(citizen);
  await setName(2,false);
  assert.equal(await applicantLabel(),code);
  await setName(3,true);
  await setName(4,undefined,'');
  assert.equal(await applicantLabel(),code);
  assert.equal((await applicant({action:'read',includeSharing:true})).shareName,false);
  await actor(third);
  const internal=await messages();
  assert.equal(lookup(internal,'Staff reply').author.mine,true);
  assert.equal(lookup(internal,'Correction requested').author.name,'Ana Torres');
  const staffLog=(await query('select tw_identity.data_staff_detail($1,$2,$3) v',[o,g,source])).workflow.history;
  assert.equal(staffLog[0].author.details.employeeId,'EMP-17');
  assert.equal(staffLog[1].author.details.employeeId,'EMP-18');
  assert.equal(staffLog[1].author.mine,true);
  // A processor receiving a reassignment can identify the previous handler
  // and manager without seeing either person's login or contact fields.
  await db.query("select tw_identity.route_write_v1($1,$2,$3,$4,1,$5,$6,'balance')",[o,g,claim,staff,backup,third]);
  await actor(backup);
  const handedOff=await board({submissionId:claim});
  const latest=handedOff.history[0];
  assert.equal(latest.actorName,assigned.coverName);
  assert.equal(latest.fromName,assigned.handlerName);
  assert.equal(latest.toName,handedOff.cases[0].handlerName);
  assert.match(latest.toName,/^Processor · [0-9A-F]{6}$/);
  assert.equal(handedOff.candidates.find(c=>c.id===third)?.name,assigned.coverName);
  assert.doesNotMatch(JSON.stringify(handedOff),/private-login|staff · |@|EMP-1/);
  await actor(staff);
  await db.exec(`update tw_identity.memberships set status='revoked' where principal_id='${staff}'`);
  assert.equal((await identity(citizen,true)).details,undefined);
  await actor(third);
  const afterRevocation=await board({submissionId:source});
  assert.match(afterRevocation.cases[0].handlerName,/^Staff · [0-9A-F]{6}$/);
  assert.doesNotMatch(JSON.stringify(afterRevocation.history),/Ana Torres|Permit Desk/);
  await checkStaffFeed({db,read,actor,viewer,citizen,staff,inbox});
 }finally{await db.exec('rollback');}
}
