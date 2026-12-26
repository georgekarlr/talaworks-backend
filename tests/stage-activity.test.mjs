import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import {test} from 'node:test';

test('stage completion, pinned continuation and private conversation',async()=>{
const db=new PGlite(),read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
const o=id(),g=id(),t=id(),citizen=id(),staff=id(),boss=id(),receiver=id(),sid=id(),page=id(),q=id();
const run=async s=>(await db.query(s)).rows[0];
const actor=a=>db.exec("set test.actor='"+a+"'");
const staffCmd=async (n,k)=>(await run("select tw_identity.data_staff_command('"+o+"','"+g+"','"+sid+"',"+n+",'"+k+"','Test') v")).v;
try{
await db.exec(read('tests/fixtures/connected-outcomes.sql')+'begin;'+read('docs/sql/interactive-runtime.sql')+read('docs/sql/connected-outcomes.sql')+read('docs/sql/stage-activity.sql')+'commit;');
await db.exec(`insert into tw_identity.organizations values('${o}','active');
insert into tw_identity.groups values('${o}','${g}','paused','${boss}','Source'),('${o}','${t}','active','${receiver}','Target');
insert into tw_identity.group_grants values('${o}','${g}','${staff}','Manager'),('${o}','${g}','${boss}','Owner'),('${o}','${t}','${receiver}','Owner');
insert into tw_identity.intake_rule_versions values('${o}','${t}',1,'[]');`);
await db.exec(`create function tw_identity.data_rule_for_applicant(uuid,uuid) returns tw_identity.intake_rule_versions language sql as $$
 select * from tw_identity.intake_rule_versions where org_id=$1 and group_id=$2 order by version desc limit 1
$$;alter table tw_identity.data_submissions alter column created_at set default clock_timestamp();`);
const next=id(),q2=id();
const screen=(key,question,fallback,outcome)=>({id:key,stage:id(),title:key,instructions:'',items:[{id:question,kind:'short_text',required:true,label:'Name',help:'',choices:[]}],rules:[],fallback,outcome});
const flow={format:'ordered-v1',forms:[
 screen(page,q,next,{role:'Owner',independent:true,next:'finish',checkpoint:true,message:'Step completed',delivery:'status_only'}),
 screen(next,q2,'review',{role:'information',independent:false,next:'finish',message:'All done'})]};
const act=async(data={})=>(await db.query('select public.tw_case_activity_v1($1) r',[JSON.stringify({groupId:g,organizationId:o,submissionId:sid,action:'read',...data})])).rows[0].r;
const advance=async(submissionId,screen,answers)=>(await db.query("select tw_identity.flow_command_v1($1) r",[JSON.stringify({action:'advance',submissionId,organizationId:o,groupId:g,expectedRevision:1,screen,answers})])).rows[0].r.progress;
const submit=key=>db.exec("update tw_identity.data_submissions set status='submitted',revision=3,receipt_id=gen_random_uuid(),submitted_at=clock_timestamp() where id='"+key+"'");
await actor(boss);
await db.exec(`insert into tw_identity.form_design_v1 values('${o}','${g}',1,'${JSON.stringify(flow)}');
insert into tw_identity.intake_rule_versions(org_id,group_id,version,metadata_fields) values('${o}','${g}',1,'[{"id":"68a36f58-301a-4aed-a709-1b85ab82dd30","type":"long_text","label":"Interactive application · v1","required":true}]');
update tw_identity.groups set status='active' where id='${g}';`);
await actor(citizen);
await db.exec(`insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version) values('${sid}','${o}','${g}','${citizen}',1)`);
await assert.rejects(advance(sid,next,{[q2]:'Skip'}));
const saved=await advance(sid,page,{[q]:'Yes'});
assert.equal(saved.screen,'review');assert.equal(saved.nextForm,next);
const send={action:'send',expectedRevision:3,requestId:id(),body:'Question'};
await assert.rejects(act(send));await submit(sid);
assert.equal((await act(send)).messages.length,1);assert.equal((await act(send)).messages.length,1);
await assert.rejects(act({...send,body:'Reused'}));
const start={action:'continue',expectedRevision:5,requestId:id(),confirm:true};
await assert.rejects(act(start));
await actor(receiver);await assert.rejects(act());
await actor(staff);await staffCmd(3,'start_review');
await assert.rejects(act({...send,requestId:id()}));
assert.equal((await act({...send,requestId:id(),body:'Reply',expectedRevision:4})).messages.length,2);
await assert.rejects(staffCmd(4,'approve'));
await actor(boss);await staffCmd(4,'approve');await assert.rejects(act(start));
await actor(citizen);
assert.equal((await act()).message,'Step completed');
await db.exec(`update tw_identity.groups set status='paused' where id='${g}'`);
await assert.rejects(act(start));await db.exec(`update tw_identity.groups set status='active' where id='${g}'`);
const child=(await act(start)).childId;assert.ok(child);assert.equal((await act(start)).childId,child);
const prior=(await act({submissionId:child}));assert.equal(prior.visits.length,2);assert.equal(prior.messages.length,2);
await assert.rejects(advance(child,page,{[q]:'Redo'}));
const last=await advance(child,next,{[q2]:'Second'});assert.deepEqual(last.path,[next]);assert.equal(last.entry,next);
assert.equal(last.answers[q],undefined);await submit(child);
const final=await act({submissionId:child});
assert.equal(final.success,true);assert.equal(final.message,'All done');assert.equal(final.canSend,false);
assert.equal((await act()).canSend,false);
await actor(receiver);await assert.rejects(act({submissionId:child}));
}finally{await db.close()}
});
