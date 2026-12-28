import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';

// Use the same workflow, queue and Action Center fixture as the deadline checks.
export async function checkWorkload({db,read,query,actor,staff,viewer,citizen,waiting,o,g,inbox}){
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
 `+read('docs/sql/stage-routing.sql')+read('docs/sql/stage-assignees.sql'));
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
 }finally{await db.exec('rollback');}
}
