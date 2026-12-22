// Only the disposable runner supplies this context. No external database input.
import assert from 'node:assert/strict';
import {readFileSync,mkdtempSync,writeFileSync,rmSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {setTimeout as delay} from 'node:timers/promises';
import {installAccounts,users,workspace,submit} from './check-output-accounts.mjs';
import {withPilotApp} from './pilot-http-fixture.mjs';
import {checkpointSQL,compareSnapshots,differences,verifySource} from './output-recovery-checkpoint.mjs';

async function capture({db,query}){
 await db.exec('begin read only');
 try{
  const rows=await query(checkpointSQL());
  assert.equal(rows.length,1);
  return rows[0].checkpoint;
 }finally{await db.exec('rollback');}
}

function checkCLI(example){
 const dir=mkdtempSync(join(tmpdir(),'tw-evidence-'));
 const entry=fileURLToPath(new URL('./output-recovery-checkpoint.mjs',import.meta.url));
 const run=(status,...args)=>{
  const result=spawnSync(process.execPath,[entry,...args],{cwd:dir,encoding:'utf8'});
  assert.equal(result.status,status);
  return result.stdout+result.stderr;
 };
 try{
  assert.equal(run(0,'--sql'),checkpointSQL()+'\n');
  const write=(name,value)=>writeFileSync(join(dir,name),JSON.stringify(value),{mode:0o600});
  write('source',example);
  assert.match(run(0,'--check','source'),/Source metadata matches/);
  assert.match(run(1,'--compare','source','source'),/later independent/);
  const later={...example,captured_ms:example.captured_ms+1};
  write('target',later);
  assert.match(run(0,'--compare','source','target'),/Selected checkpoint fields match/);
  write('target',{...later,scopes:{...later.scopes,sessions:'0'.repeat(64)}});
  assert.equal(run(1,'--compare','source','target').trim(),'Review differences in sessions');
  write('source',{...example,locks:{...example.locks,queued_locks:1}});
  assert.match(run(1,'--check','source'),/baseline in locks/);
  writeFileSync(join(dir,'source'),'{');
  assert.match(run(1,'--check','source'),/Cannot read checkpoint/);
 }finally{rmSync(dir,{recursive:true,force:true});}
}

function checkFormat(sample){
 const baseline=JSON.parse(readFileSync(new URL('./output-recovery-baseline.json',import.meta.url),'utf8'));
 const example={...baseline,scopes:sample.scopes,captured_ms:sample.captured_ms};
 checkCLI(example);
 verifySource(example);
 compareSnapshots(example,{...example,captured_ms:example.captured_ms+1});
 assert.throws(()=>compareSnapshots(example,example),/later independent/);
 for(const key of ['policy','accounts','locks','catalog','installation']){
  const changed={...example,[key]:null};
  assert.throws(()=>verifySource(changed),new RegExp(key));
 }
 const malformed=[null,{}, {...example,extra:true},{...example,scopes:{}},
  {...example,scopes:{...example.scopes,sessions:null}}];
 for(const value of malformed){
  assert.throws(()=>verifySource(value),/incomplete/);
  assert.throws(()=>compareSnapshots(example,value),/incomplete/);
 }
 // Synthetic schema and migration history must never satisfy the hosted baseline.
 assert.throws(()=>verifySource(sample),/catalog/);
}

async function negative(ctx,source,sql,section){
 await ctx.db.exec('begin');
 try{
  await ctx.db.exec(sql);
  const [row]=await ctx.query(checkpointSQL());
  assert.ok(differences(source,row.checkpoint).includes(section),'Missed drift in '+section);
 }finally{await ctx.db.exec('rollback');}
}

export async function checkCheckpoint(ctx){
 // Add minimal stand-ins only in the synthetic database, before the owner
 // loses bootstrap privileges. Never load hosted migration bodies or accounts.
 await ctx.db.exec(`create schema supabase_migrations;
  create table supabase_migrations.schema_migrations(version text primary key,name text);
  insert into supabase_migrations.schema_migrations values ('1','synthetic');`);
 await installAccounts(ctx);
 await ctx.db.exec('alter table tw_identity.memberships add can_create_groups boolean default false');
 const a=await users(ctx);
 const {owner,applicant,processor,otherSession}=a;
 await withPilotApp(Object.values(a),ctx.db.withAuthenticator,async request=>{
  for(const user of Object.values(a))await request(user,'/auth/session');
  const w=await workspace(ctx,a);
  const before=await capture(ctx);
  checkFormat(before);
  for(const user of Object.values(a)){
   for(const field of ['token','id','email','session_id'])assert.ok(!JSON.stringify(before).includes(user[field]));
  }
  console.log('PASS read-only capture, offline comparison CLI, metadata baseline, malformed evidence and duplicate sample checks');
  const stale=await ctx.db.checkpoint();
  const f=await submit(request,a,w);
  const received=await capture(ctx);
  assert.deepEqual(differences(before,received),['data_submissions']);
  await request(processor,f.action,200,{command:'start_review',expectedRevision:3,reason:'Review'});
  await ctx.query('delete from auth.sessions where id=$1',[applicant.session_id]);
  await ctx.query("update tw_identity.memberships set status='revoked' where principal_id=$1",[processor.id]);
  const cutoff=await capture(ctx);
  assert.deepEqual(differences(received,cutoff),['sessions','memberships','data_submissions','data_case_events','data_case_workflow']);
  await request(applicant,'/auth/session',403);
  await request(processor,w.inbox,403);
  assert.equal((await request(otherSession,f.mine)).receiptId,f.submitted.receiptId);
  console.log('PASS workflow, receipt, session and membership changes affect the intended comparisons');
  await negative(ctx,cutoff,"update supabase_migrations.schema_migrations set name='different'",'catalog');
  await negative(ctx,cutoff,'grant select(id) on tw_identity.data_submissions to anon','catalog');
  await negative(ctx,cutoff,'alter table tw_identity.data_submissions enable row level security','catalog');
  await negative(ctx,cutoff,'update tw_identity.data_intake_gate set enabled=false','installation');
  await negative(ctx,cutoff,"update tw_identity.group_grants set preset='Viewer' where preset='Processor'",'group_grants');
  await negative(ctx,cutoff,'update tw_identity.data_submissions set receipt_id=gen_random_uuid()','data_submissions');
  await negative(ctx,cutoff,'update auth.sessions set id=gen_random_uuid()','sessions');
  console.log('PASS changed migration, grant, row security, switch, role, receipt and equal-count session substitution detected');
  await delay(2);
  compareSnapshots(cutoff,await capture(ctx));
  const current=await ctx.db.checkpoint();
  await stale();
  const recoveredOld=await capture(ctx);
  compareSnapshots(before,recoveredOld);
  assert.throws(()=>compareSnapshots(cutoff,recoveredOld),/sessions, memberships, data_submissions, data_case_events, data_case_workflow/);
  await request(applicant,'/auth/session');
  assert.deepEqual((await request(processor,w.inbox)).items,[]);
  assert.deepEqual((await request(otherSession,'/data-submissions')).items,[]);
  console.log('PASS stale archive matched its earlier state but lost the receipt and reinstated revoked access');
  await current();
  compareSnapshots(cutoff,await capture(ctx));
  await request(applicant,'/auth/session',403);
  await request(processor,w.inbox,403);
  assert.equal((await request(otherSession,f.mine)).receiptId,f.submitted.receiptId);
  assert.equal((await request(owner,f.detail)).workflow.state,'in_review');
  console.log('PASS cutoff archive matched and preserved receipt, review state and both revocations over HTTP');
 },true);
}
