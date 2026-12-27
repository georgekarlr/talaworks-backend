import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';

export async function checkAnalytics({db,read,query,actor,staff,viewer,citizen,o,g}){
 await db.exec('begin;'+read('docs/sql/group-analytics.sql'));
 try{
  const processor=await query("select principal_id v from tw_identity.group_grants where preset='Processor'");
  const manager=await query("select principal_id v from tw_identity.group_grants where preset='Manager'");
  const groupRevision=await query('select revision v from tw_identity.groups');
  const start=await query("select (tw_identity.work_date_v1()-9)::text v");
  const end=await query("select (tw_identity.work_date_v1()-6)::text v");
  const report=async patch=>(await query('select tw_identity.group_dashboard_v1($1) v',[{action:'analytics',groupId:g,organizationId:o,groupRevision,start,end,...patch}])).report;
  const denied=async patch=>{
   await db.exec('savepoint denied');
   await assert.rejects(report(patch));
   await db.exec('rollback to denied;release savepoint denied');
  };
  const done=id(),late=id(),open=id(),replaced=id(),replacement=id();
  await db.exec(`
   insert into tw_identity.stage_deadlines_v1 values('${o}','${g}','default',now()-interval '25 days',
    '{"days":2,"week":[1,2,3,4,5,6,7],"pause":true,"holidays":[]}');
   insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,submitted_at,receipt_id)
   select sid,'${o}','${g}','${citizen}',ver,'submitted','${start} 00:00:00+08'::timestamptz,gen_random_uuid()
   from (values ('${done}'::uuid,1),('${late}',2),('${open}',1),('${replaced}',1)) v(sid,ver);
   insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,submitted_at,receipt_id,replaces_id)
    values('${replacement}','${o}','${g}','${citizen}',1,'submitted',now(),gen_random_uuid(),'${replaced}');
   insert into tw_identity.data_case_workflow values('${done}','closed','approved',now()),('${late}','closed','rejected',now());
   insert into tw_identity.data_case_events(submission_id,revision,actor_id,state,created_at) values
    ('${done}',2,'${processor}','in_review','${start} 02:00+08'),
    ('${done}',3,'${staff}','approved','${start} 05:00+08'),
    ('${done}',4,'${staff}','closed','${start} 06:00+08'),
    ('${late}',2,'${processor}','in_review','${end} 02:00+08'),
    ('${late}',3,'${manager}','rejected','${end} 03:00+08');
   insert into tw_identity.group_assignments_v1 values('${o}','${g}','${open}','${staff}','${start} 03:00+08',1);
   insert into tw_identity.staff_cover_v1(org_id,group_id,staff,backup,starts,ends,created_by)
    values('${o}','${g}','${staff}','${processor}',tw_identity.work_date_v1(),tw_identity.work_date_v1(),'${manager}')
    on conflict(org_id,group_id,staff) do update set starts=excluded.starts,ends=excluded.ends,backup=excluded.backup;
   insert into tw_identity.group_routing_v1 values('${o}','${g}',false,'[{"id":"${processor}","capacity":8}]','${staff}')
   on conflict(org_id,group_id) do update set roster=excluded.roster;
  `);
  await actor(staff);
  const data=await report(),m=data.summary;
  assert.equal(data.scope,'group');
  assert.equal(m.received,4);
  assert.equal(m.started,2);
  assert.equal(m.approved,1);
  assert.equal(m.rejected,1);
  assert.equal(m.timed,2);
  assert.equal(m.seconds,7200);
  assert.equal(m.onTime,1);
  assert.equal(m.late,1);
  assert.equal(m.overdue,1);
  assert.equal(data.daily[0].incoming,4);
  assert.equal(data.daily[1].decided,1);
  assert.equal(data.staff.find(s=>s.id===processor).capacity,8);
  assert.equal(data.staff.find(s=>s.id===staff).metrics.assigned,1);
  assert.equal(data.stages[0].metrics.oldest,9);
  assert.equal((await report({start:end})).summary.received,0);
  assert.equal((await report({start:end})).summary.seconds,3600);
  assert.equal((await report({start:end})).summary.active,m.active);
  for(const bad of [{start:end,end:start},{start:'2000-01-01'},{end:'2099-01-01'},{groupRevision:0},{scope:'group'}])
   await denied(bad);
  await actor(manager);
  assert.equal((await report()).summary.late,1);
  await actor(processor);
  const own=await report();
  assert.equal(own.scope,'personal');
  assert.deepEqual(own.staff.map(s=>s.id),[processor]);
  assert.equal(own.summary.received,0);
  assert.equal(own.summary.overdue,1);
  assert.equal(own.summary.started,1); // Version 2 is restricted for this member.
  assert.equal(own.summary.approved,0);
  assert.equal(own.summary.rejected,0);
  assert.equal(own.summary.seconds,null);
  assert.ok(!JSON.stringify(own).includes(staff));
  await actor(viewer);await denied();
  await actor(citizen);await denied();
 }finally{await db.exec('rollback;');await actor(staff);}
}
