// Static dependency/contract guard; not an executable migration or database integration test.
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const sequence=[
 ['recovery-inspection',69,3],['terminal-removal',72,3],['signed-removal',null,0],
 ['recovery-continuation',75,1],['recovery-evidence-continuation',76,3],['recovery-expanded-targets',79,0],
 ['attachment-retirement',79,1],['unspent-retirement',80,1],
 ['owner-admission',null,0],['extended-admission',null,0],['owner-serving',null,0],['owner-discovery',null,0],
 ['applicant-serving',null,0],['staff-serving',null,0],['conversation-assignment-serving',null,0]
] as const;
const sql=(name:string)=>readFileSync(new URL('../docs/sql/hosted-d3-workflow-'+name+'-candidate.sql',import.meta.url),'utf8');
function lastDefinition(name:string){
 const prefix=new RegExp('CREATE (?:OR REPLACE )?FUNCTION tw_identity\\.'+name+'\\(', 'gi');
 let result='';
 for(const [file] of sequence){
  const source=sql(file);
  for(const m of source.matchAll(prefix)){
   const start=m.index!;const tail=source.slice(start);const end=tail.search(/\nCREATE (?:OR REPLACE )?FUNCTION|\nCOMMIT;/i);
   result=end<0?tail:tail.slice(0,end);
  }
 }
 assert.ok(result,name);return result;
}
test('late recovery and retirement candidate table-count prerequisites are consecutive in source',()=>{
 let count=69;
 for(const [file,expected,added] of sequence){
  const source=sql(file);
  if(expected!==null){
   assert.equal(count,expected,file);
   assert.match(source,new RegExp("relkind IN \\('r','p'\\)\\)<>"+expected+"\\b"),file);
  }
  assert.equal([...source.matchAll(/^CREATE TABLE tw_identity\\.\\w+/gmi)].length,added,file);
  count+=added;
 }
 assert.equal(count,81);
});
test('final recovery projection preserves recheck fields, session binding and exact draft-detached exception',()=>{
 const page=lastDefinition('workflow_recovery_jobs_page_v1');
 for(const key of ['canApproveRecheck','canRecheck','canRenew','recheck-approved-held','recheck-expired-held','recheck-unconfirmed-held'])assert.ok(page.includes("'"+key+"'"),key);
 assert.ok(page.includes('workflow_recovery_recheck_opens_v1'));
 assert.ok(page.includes("o.operator_session::text=auth.jwt()->>'session_id'"));
 for(const name of ['workflow_recovery_scope_v1','workflow_recovery_jobs_page_v1','workflow_recovery_candidates_v1']){
  const body=lastDefinition(name);
  assert.ok(body.includes("x.attachment_id=p.attachment_id AND x.org_id=p.org_id AND x.kind='draft-detached'"),name);
 }
});
test('evidence settlement requires original session, both gates and exact terminal zero-hold postcondition',()=>{
 const body=lastDefinition('workflow_removal_settle_evidence_v1');
 assert.ok(body.includes('workflow_attachment_recovery_enabled AND workflow_attachment_removal_enabled'));
 assert.ok(body.includes("e.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id'"));
 assert.ok(body.includes('h.remaining_bytes=0'));
 assert.ok(body.includes('t.intent_digest,t.evidence_digest)'));
 assert.ok(body.includes("RAISE EXCEPTION 'Settlement not confirmed'"));
});
