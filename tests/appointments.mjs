import {createHash,randomUUID as id} from 'node:crypto';
import {dashboardPatches} from './fixtures/dashboard-patches.mjs';
import assert from 'node:assert/strict';

export async function checkAppointments({db,read,query,actor,staff,viewer,citizen,waiting,o,g,inbox}){
 const preflight=async()=> (await db.query(read('docs/sql/queue-session-check.sql'))).rows[0];
 const status=async()=> (await preflight()).queue_session;
 await db.exec('begin;');
 try{
  await db.exec(dashboardPatches(read('docs/sql/assignment-follow-up.sql'),'followup_patch','$b$);'));
  await db.exec(read('docs/sql/group-analytics.sql'));
  assert.equal(await status(),'review_required');
  await db.exec(read('docs/sql/appointments.sql'));
  assert.equal(await status(),'ready_to_apply');
  await rehearseQueueMigration(db,read,preflight);
  const rev=await query('select revision v from tw_identity.groups');
  const header={organizationId:o,groupId:g};
  const board=patch=>query('select tw_identity.group_dashboard_v1($1) v',[{...header,action:'queue',...patch}]);
  const rule={kind:'inspection',place:'Inspection desk',week:[1,2,3,4,5,6,7],start:480,end:600,
   minutes:30,limit:1,closed:[],self:true,move:true,cancel:true,cutoff:12};
  const change={action:'appointment_rule',confirm:true,groupRevision:rev,stage:'default',version:2,rule};
  const denies=async(fn,code)=>{
   await db.exec('savepoint refusal');
   await assert.rejects(fn,code?{code}:undefined);
   await db.exec('rollback to refusal;release savepoint refusal');
  };
  await actor(viewer);await denies(()=>board(change),'42501');
  await actor(staff);
  assert.equal('self' in await board({}),false);
  assert.equal((await board({expectedActor:staff})).self,staff);
  await denies(()=>board({expectedActor:viewer}),'42501');
  await denies(()=>board({...change,rule:{...rule,minutes:0}}),'22023');
  await denies(()=>board({...change,rule:{...rule,closed:['2026-02-30']}}));
  await board(change);
  assert.deepEqual((await board()).targets[0].schedule,rule);
  assert.equal(await query('select tw_identity.appointment_rule_v1(s) v from tw_identity.data_submissions s where s.id=$1',[waiting]),null);
  const s=id(),other=id();
  await db.exec(`insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,status,submitted_at,receipt_id)
    values('${s}','${o}','${g}','${citizen}',1,'submitted',clock_timestamp(),gen_random_uuid()),
    ('${other}','${o}','${g}','${citizen}',1,'submitted',clock_timestamp(),gen_random_uuid());`);
  const activity=(sid,patch)=>query('select tw_identity.case_activity_v1($1) v',[{...header,action:'read',submissionId:sid,...patch}]);
  const view=async(sid=s)=>(await activity(sid,{slots:true})).appointment;
  const update=async(booking,sid=s,rid=id())=>(await activity(sid,{action:'appointment',requestId:rid,confirm:true,
   expectedRevision:(await activity(sid)).revision,booking})).appointment;
  await actor(citizen);
  assert.deepEqual((await view()).actions,[]);
  await db.exec(`insert into tw_identity.data_case_workflow values('${s}','in_review',null,null),('${other}','in_review',null,null);
   insert into tw_identity.data_case_events(submission_id,revision,actor_id,state) values('${s}',1,'${staff}','in_review');`);
  assert.ok((await inbox()).items.some(x=>x.kind==='appointment_needed'));
  const {slots}=await view();
  const time=slots.at(-8),day=time.slice(0,10),later=slots.at(-1);
  const book={action:'book',time,seq:0},rid=id();
  await denies(()=>update({...book,action:'propose'}),'42501');
  await denies(()=>update({...book,time:'2001-01-01 01:00'}),'40001');
  assert.equal((await update(book,s,rid)).state,'scheduled');
  assert.equal((await update(book,s,rid)).seq,1);
  assert.ok(!(await view(other)).slots.some(t=>t.startsWith(day)));
  await denies(()=>update(book,other),'40001');
  await denies(()=>update({...book,time:later}),'40001');
  await denies(()=>update({action:'attend',seq:1}),'42501');
  await actor(staff);
  const agenda=()=>board({action:'agenda',day,groupRevision:rev+1});
  assert.equal((await agenda()).entries.length,1);
  assert.ok((await inbox()).items.some(x=>x.kind==='appointment_booked'&&x.submissionId===s));
  await denies(()=>db.exec(`update tw_identity.data_case_workflow set state='approved',decision='approved' where submission_id='${s}'`),'23514');
  await denies(()=>update({action:'attend',seq:1}),'42501');
  await actor(viewer);await denies(agenda,'42501');await denies(()=>update({action:'cancel',seq:1,reason:'No'}),'42501');
  await actor(citizen);
  await denies(()=>update({action:'move',seq:1,time:later}),'22023');
  assert.equal((await update({action:'move',seq:1,time:later,reason:'New date'})).time,later);
  assert.equal((await update({action:'cancel',seq:2,reason:'Cannot attend'})).state,'cancelled');
  await actor(staff);
  await update({action:'propose',time,seq:3});
  await actor(citizen);
  assert.equal((await update({action:'accept',seq:4})).state,'scheduled');
  await db.exec(`update tw_identity.appointment_events_v1 set slot=(now() at time zone 'Asia/Manila')+interval '8 hours',
   created_at=now()-interval '2 days' where submission_id='${s}' and seq=5;`);
  assert.ok((await inbox()).items.some(x=>x.kind==='appointment_reminder'&&x.submissionId===s));
  await denies(()=>update({action:'cancel',seq:5,reason:'Late'}),'42501');
  await db.exec(`update tw_identity.appointment_events_v1 set slot=(now() at time zone 'Asia/Manila')-interval '1 hour'
   where submission_id='${s}' and seq=5`);
  await actor(staff);
  assert.equal((await update({action:'attend',seq:5})).state,'attended');
  await denies(()=>update({action:'complete',seq:6}),'22023');
  const result=await update({action:'complete',seq:6,reason:'Passed inspection'});
  assert.equal(result.state,'completed');
  assert.deepEqual(result.actions,[]);
  assert.equal(result.history[0].reason,'Passed inspection');
  assert.equal(await query('select tw_identity.appointment_pending_v1(s) v from tw_identity.data_submissions s where s.id=$1',[s]),false);
  await db.exec(`update tw_identity.data_case_workflow set state='approved',decision='approved' where submission_id='${s}'`);
  await update({action:'propose',seq:0,time},other);
  await db.exec(`update tw_identity.appointment_events_v1 set created_at=now()-interval '26 hours' where submission_id='${other}'`);
  await actor(citizen);
  assert.equal((await view(other)).state,'expired');
  await denies(()=>update({action:'accept',seq:1},other),'42501');
  await actor(staff);
  const past=()=>db.exec(`update tw_identity.appointment_events_v1 set slot=(now() at time zone 'Asia/Manila')-interval '2 hours'
   where submission_id='${other}' and state='scheduled'`);
  await update({action:'book',seq:1,time},other);
  await past();
  assert.equal((await update({action:'miss',seq:2,reason:'Absent'},other)).state,'missed');
  await update({action:'book',seq:3,time},other);
  await past();
  await update({action:'attend',seq:4},other);
  const repeat=await update({action:'repeat',seq:5,reason:'Another inspection required'},other);
  assert.equal(repeat.state,'repeat');
  assert.ok(repeat.actions.includes('book'));
  await denies(()=>db.exec(`update tw_identity.data_case_workflow set state='approved',decision='approved' where submission_id='${other}'`),'23514');
  await board({...change,groupRevision:rev+1,rule:{kind:'off'}});
  assert.equal((await view(other)).kind,'inspection');
 }finally{await db.exec('rollback;');await actor(staff);}
}

// Run inside the appointments fixture transaction, never against hosted data.
async function rehearseQueueMigration(db,read,preflight){
 const status=async()=> (await preflight()).queue_session;
 const install=read('docs/sql/queue-session.sql');
 const inspect=async()=> (await db.query(`
  select oid,proowner,proacl,prosecdef,proconfig,prosrc
  from pg_proc where oid='tw_identity.group_dashboard_v1(jsonb)'::regprocedure
 `)).rows[0];
 const before=await inspect();
 const {prosrc}=before;
 // Before changing this baseline, reconcile every dashboard migration.
 const digest=text=>createHash('sha256').update(text).digest('hex');
 assert.equal((await preflight()).dashboard_sha256,digest(prosrc));
 assert.equal(digest(prosrc),
  '5d99b5e31c7f4b6166024d57964b274b40e4087d68fbcdeb8f6cf782fc137651');
 await db.exec('savepoint queue_rehearsal');
 await db.exec(install);
 assert.equal(await status(),'installed');
 const first=await inspect();
 assert.notEqual(first.prosrc,prosrc);
 assert.equal((await preflight()).dashboard_sha256,digest(first.prosrc));
 assert.equal(digest(first.prosrc),
  'a478e53dbb194d1592e70b132f13f3129496d9613d674fc0b46e684fcc1b763f');
 assert.deepEqual({...first,prosrc},before);
 await db.exec('rollback to queue_rehearsal; release queue_rehearsal');
 assert.equal(await status(),'ready_to_apply');
 assert.deepEqual(await inspect(),before);
 await db.exec(install);
 assert.equal(await status(),'installed');
 assert.deepEqual(await inspect(),first);
 await db.exec('savepoint duplicate_queue_migration');
 await assert.rejects(db.exec(install),/Unexpected dashboard session dependency/);
 await db.exec('rollback to duplicate_queue_migration; release duplicate_queue_migration');
 assert.deepEqual(await inspect(),first);
}
