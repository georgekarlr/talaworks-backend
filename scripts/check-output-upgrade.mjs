// Populated upgrade checks run only inside a new disposable PostgreSQL cluster.
import assert from 'node:assert/strict';
import {install,quotaFixture,audit,remaining,metered,tables as legacy} from './check-output-quota.mjs';
import {prepared} from './check-output-renewal.mjs';
import {setup,grantCleanupFixture} from './check-output-cleanup.mjs';
import {grantInspectionFixture,pending as uncertain,inspector} from './check-output-inspection.mjs';
import {pending as unused} from './check-output-unused.mjs';

export {changes,gates,migration,migrationBodies,snapshot,refused};
const changes=['replacement','cleanup','recovery','renewal','inspection','quota'];
const balances=['organization_database_quota_v1','database_attempt_completion_v1','database_case_completion_v1'];

async function gates(ctx,enabled){
 const names=await ctx.query(`select column_name from information_schema.columns
  where table_schema='tw_identity' and table_name='data_intake_gate' and data_type='boolean' and column_name<>'singleton'`);
 assert.ok(names.length>0);
 const assignments=names.map(({column_name:name})=>{
  assert.match(name,/^(?:[a-z_]+_)?enabled$/);
  return name+'='+enabled;
 });
 await ctx.db.exec('update tw_identity.data_intake_gate set '+assignments.join(','));
}

// Execute the actual guarded bodies in order with a single commit boundary.
function migrationBodies(ctx,names){
 return names.map(name=>{
  const sql=ctx.sql('d2-output-'+name+'-candidate').trim();
  assert.deepEqual(sql.match(/^(?:begin|commit|rollback);$/gmi),['begin;','commit;']);
  assert.match(sql,/^(?:--[^\n]*\n)*begin;\n/);
  assert.ok(sql.endsWith('\ncommit;'));
  return sql.replace(/^(?:--[^\n]*\n)*begin;\n/,'').replace(/\ncommit;$/,'');
 });
}

function migration(ctx,names,baseline,extra=''){
 const bodies=migrationBodies(ctx,names);
 const opt=baseline?"set local tw.output_quota_baseline='"+baseline+"';":'';
 return ['begin;',opt,...bodies,extra,'commit;'].join('\n');
}

async function records(ctx,names){
 const statements=names.map(name=>`select '${name}' name,
  md5(coalesce(jsonb_agg(to_jsonb(r) order by to_jsonb(r)::text)::text,'[]')) digest from tw_identity.${name} r`);
 return ctx.query(statements.join(' union all ')+' order by name');
}

async function snapshot(ctx,names){
 const data=await records(ctx,[...names,...balances,'data_intake_gate']);
 // Rolled-back DDL consumes OIDs. Compare type names and composite fields
 // instead of treating a different catalog allocation as a schema change.
 const schema=await ctx.query(`select p.oid::regprocedure::text name,md5(pg_get_functiondef(p.oid)) digest,p.proacl::text acl
  from pg_proc p where pronamespace in ('tw_identity'::regnamespace,'tw_attachment_http_private'::regnamespace,'public'::regnamespace)
  union all select tgrelid::regclass||'.'||tgname,md5(pg_get_triggerdef(oid)),tgenabled::text from pg_trigger where not tgisinternal
  union all select c.relname,md5(string_agg(a.attname||':'||format_type(a.atttypid,a.atttypmod)
    ||':'||a.attnotnull,',' order by attnum)),c.relacl::text
   from pg_class c join pg_attribute a on a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
   where c.relnamespace='tw_identity'::regnamespace and c.relkind in ('r','c') group by c.oid
  order by 1,2`);
 return {data,schema};
}

async function refused(ctx,names,sql,pattern){
 const before=await snapshot(ctx,names);
 try{await assert.rejects(ctx.db.exec(sql),pattern);}
 finally{await ctx.db.exec('rollback');}
 assert.deepEqual(await snapshot(ctx,names),before);
}

async function originalUpgrade(ctx,begin){
 const {db,act}=ctx;
 const draft=await begin(),page=await draft.page(),charge=await draft.charge();
 const released=await begin();
 await act(released.approver);
 await released.approve(2);
 await act(released.applicant);
 const list=await released.list();
 assert.deepEqual(list.items.map(i=>i.attachmentId),[released.previous.attachmentId]);
 const full=migration(ctx,changes,'before_replacement');
 await refused(ctx,legacy,full,/Disable staff transfers/);
 await gates(ctx,false);
 const frozen=await snapshot(ctx,legacy);
 await db.fork('review_full');
 // Simulate a full organization without generating a gigabyte of filler.
 // This copy is discarded before the normal generated limit is tested.
 await db.exec('alter table tw_identity.organization_database_quota_v1 alter column limit_bytes drop expression');
 await ctx.query('update tw_identity.organization_database_quota_v1 set limit_bytes=used_bytes+reserved_bytes where org_id=$1',[draft.org]);
 await refused(ctx,legacy,full,/Output quota upgrade exceeds available capacity/);
 console.log('PASS one organization without room for the new fields prevents the entire upgrade');
 await db.fork('review_upgrade','review_populated');
 assert.deepEqual(await snapshot(ctx,legacy),frozen);
 await refused(ctx,legacy,migration(ctx,changes),/Inactive output quota/);
 await refused(ctx,legacy,migration(ctx,changes,'before_quota'),/Unexplained output quota drift/);
 console.log('PASS populated installation requires closed transfers and the exact previous schema');
 await ctx.query('update tw_identity.organization_database_quota_v1 set used_bytes=used_bytes+1 where org_id=$1',[draft.org]);
 await refused(ctx,legacy,full,/Unexplained output quota drift/);
 await ctx.query('update tw_identity.organization_database_quota_v1 set used_bytes=used_bytes-1 where org_id=$1',[draft.org]);
 await refused(ctx,legacy,migration(ctx,changes,'before_replacement','select 1/0;'),/division by zero/);
 console.log('PASS one-byte mismatch and failure after accounting roll back all six changes');
 await db.exec(full);
 for(const f of [draft,released])await audit(ctx,f);
 assert.equal(await ctx.one(`select count(*)::int v from pg_proc p where pronamespace='tw_identity'::regnamespace
  and proname like '%_v4' and exists(select from pg_roles r
   where r.rolname in ('anon','authenticated','service_role','authenticator','tw_attachment_service','tw_attachment_cleanup')
   and has_function_privilege(r.oid,p.oid,'execute'))`),0);
 assert.deepEqual(await records(ctx,['data_intake_gate']),frozen.data.filter(x=>x.name==='data_intake_gate'));
 await gates(ctx,true);
 await act(draft.author);
 assert.deepEqual(await draft.page(),page);
 assert.equal(await draft.charge(),charge);
 await act(released.applicant);
 assert.deepEqual(await released.list(),list);
 assert.equal(await released.charge(),charge);
 console.log('PASS existing draft and applicant release retain their views and file charges with updated row sizes');
 await db.fork('review_restore','review_populated');
 assert.deepEqual(await snapshot(ctx,legacy),frozen);
 console.log('PASS fresh copy of the pre-upgrade database matches the original records, functions, grants and triggers');
}

async function historicalUpgrade(ctx,begin){
 const {db}=ctx;
 await db.fork('review_prior','postgres');
 await gates(ctx,false);
 await db.exec(migration(ctx,changes.slice(0,-1)));
 await grantCleanupFixture(ctx);
 const key=await grantInspectionFixture(ctx);
 await gates(ctx,true);
 const cancelled=await unused(ctx,begin);
 const receipt=await cancelled.cancel();
 const active=await unused(ctx,begin);
 await active.firstDispatch();
 const unknown=await uncertain(ctx,begin);
 const job=await unknown.approveInspection(await unknown.request());
 assert.deepEqual(await inspector(ctx,unknown,key).recover(job),{status:'observed-held'});
 const renewal=await prepared(ctx,setup);
 await renewal.renew();
 const history=await renewal.history(),renewalCharge=await renewal.charge();
 const fixtures=[cancelled,active,unknown],holds=[];
 for(const f of fixtures)holds.push(await remaining(ctx,f));
 assert.ok(holds.every(n=>n>0));
 await gates(ctx,false);
 const quota=migration(ctx,['quota'],'before_quota');
 const before=await snapshot(ctx,metered);
 await db.fork('review_repaired');
 await refused(ctx,metered,migration(ctx,['quota'],'before_replacement'),/Invalid populated/);
 await db.exec('update tw_identity.data_intake_gate set multipart_commit_enabled=true');
 await refused(ctx,metered,quota,/open gate/);
 await gates(ctx,false);
 await db.exec('alter table tw_identity.invitations disable trigger zz_database_quota_v1');
 await refused(ctx,metered,quota,/Incomplete output accounting inventory/);
 await db.exec('alter table tw_identity.invitations enable trigger zz_database_quota_v1');
 console.log('PASS wrong history baseline, open multipart gate and disabled meter all block reconciliation');
 await ctx.query('update tw_identity.database_attempt_completion_v1 set org_id=$2 where attempt_id=$1',
  [active.c.attemptId,cancelled.org]);
 await refused(ctx,metered,quota,/Output completion scope mismatch/);
 await ctx.query('update tw_identity.database_attempt_completion_v1 set org_id=$2 where attempt_id=$1',
  [active.c.attemptId,active.org]);
 await ctx.query('update tw_identity.organization_database_quota_v1 set reserved_bytes=reserved_bytes-1 where org_id=$1',[active.org]);
 await refused(ctx,metered,quota,/Unexplained output quota drift/);
 await ctx.query('update tw_identity.organization_database_quota_v1 set reserved_bytes=reserved_bytes+1 where org_id=$1',[active.org]);
 console.log('PASS cross-organization completion record and one-byte reserve drift stop the upgrade');
 // Deliberately corrupt only the disposable copy. Re-enable its history
 // guards before checking that even structurally valid foreign keys fail.
 await db.exec(`alter table tw_identity.output_unused_claims_v4 disable trigger unused_claim_immutable_v4;
  update tw_identity.output_unused_claims_v4 set cancelled_at=cancelled_at+interval '1 second';
  alter table tw_identity.output_unused_claims_v4 enable trigger unused_claim_immutable_v4;`);
 await refused(ctx,metered,quota,/Unverified historical output cancellation/);
 await db.fork('review_mislinked','review_prior');
 await db.exec('alter table tw_identity.output_inspection_requests_v4 disable trigger output_inspection_fixed_v4');
 await ctx.query('update tw_identity.output_inspection_requests_v4 set reservation_id=$1',[active.id]);
 await db.exec('alter table tw_identity.output_inspection_requests_v4 enable trigger output_inspection_fixed_v4');
 await refused(ctx,metered,quota,/Unverified historical output inspection/);
 console.log('PASS mismatched cancellation time and inspection linked to another organization block all credits');
 await db.fork('review_settled','review_prior');
 await refused(ctx,metered,migration(ctx,['quota'],'before_quota','select 1/0;'),/division by zero/);
 assert.deepEqual(await snapshot(ctx,metered),before);
 await db.exec(quota);
 assert.deepEqual(await records(ctx,metered),before.data.filter(x=>metered.includes(x.name)));
 for(const [i,f] of fixtures.entries()){
  await audit(ctx,f);
  assert.equal(await remaining(ctx,f),i===0?0:holds[i]);
  assert.equal(await f.charge(),i===0?f.before:f.held);
 }
 await audit(ctx,renewal);
 assert.deepEqual(await renewal.history(),history);
 assert.equal(await renewal.charge(),renewalCharge);
 console.log('PASS renewal history and both file charges survive reconciliation');
 console.log('PASS only the verified cancellation returns its completion reserve',holds[0]);
 await refused(ctx,metered,quota,/Output quota baseline mismatch/);
 await gates(ctx,true);
 assert.equal(await unknown.status(job),'observed-held');
 assert.equal((await active.state()).dispatches,1);
 const settled=await audit(ctx,cancelled);
 assert.deepEqual(await cancelled.cancel(),receipt);
 assert.deepEqual(await audit(ctx,cancelled),settled);
 assert.equal((await cancelled.state()).settled,true);
 const next=await unused(ctx,begin);
 await next.cancel();
 assert.equal(await remaining(ctx,next),0);
 await audit(ctx,next);
 console.log('PASS historical cancellation retries are stable and new cancellations return their reserve');
 console.log('PASS dispatch and inspected uncertainty retain their full holds and a second upgrade cannot reapply credits');
}

export async function checkOutputUpgrade(base){
 await install(base,{baselineOnly:true});
 const {ctx,begin}=quotaFixture(base);
 await ctx.db.fork('review_populated');
 await originalUpgrade(ctx,begin);
 await historicalUpgrade(ctx,begin);
}
