import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';
import assert from 'node:assert/strict';
import test from 'node:test';
import {randomUUID} from 'node:crypto';
import {approvalFixture} from '../scripts/check-approval-journey.mjs';
import {createStorageMetadataAdapter} from '../src/workers/storage-metadata-adapter.ts';
import {createGateway} from '../src/http/gateway.ts';

// Use the application's gateway and the actual SQL receipt function. Only the
// HTTP transport and account sessions are simulated. No remote credentials.
test('receipt permissions and confirmation survive the SQL to Worker round trip',async t=>{
 const f=await approvalFixture(true,101);
 t.after(()=>f.close());
 const rpc='public.tw_d2_acknowledge_output(uuid,uuid,uuid,boolean)';
 const roles=['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'];
 for(const role of roles){
  const [row]=await f.query(`select
    has_function_privilege($1::name,$2::text,'EXECUTE') as confirm,
    has_function_privilege($1::name,'tw_identity.acknowledge_output(uuid,uuid,uuid,boolean)','EXECUTE') as internal,
    has_function_privilege($1::name,'tw_identity.capture_output_receipt()','EXECUTE') as capture,
    has_function_privilege($1::name,'tw_identity.guard_output_closure()','EXECUTE') as guard,
    has_table_privilege($1::name,'tw_identity.output_receipts','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') as direct`,[role,rpc]);
  const allowed=role==='authenticated';
  assert.deepEqual(row,{confirm:allowed,internal:allowed,capture:false,guard:false,direct:false},role);
 }
 assert.equal(await f.scalar("select relrowsecurity v from pg_class where oid='tw_identity.output_receipts'::regclass"),true);
 await f.staff('start_review',3);
 await f.outputs(f.approver,await f.stage());
 const {outputReceipt}= (await f.history()).workflow;
 assert.equal(outputReceipt.documentCount,101);
 assert.equal(outputReceipt.acknowledgedAt,null);
 await assert.rejects(f.staff('close',5),/acknowledgment pending/);

 const origin='https://fixture.invalid';
 let attempts=0;
 const gateway=createGateway({url:origin,publishableKey:'sb_publishable_fixture'},async(url,init)=>{
  assert.equal(url,origin+'/rest/v1/rpc/tw_d2_acknowledge_output');
  assert.equal(init?.method,'POST');
  const actor=new Headers(init?.headers).get('authorization');
  const body=JSON.parse(String(init?.body));
  assert.deepEqual(Object.keys(body).sort(),['p_confirm','p_id','p_receipt','p_release']);
  assert.equal(body.p_id,f.id);
  attempts++;
  try{
   const result=await f.acknowledge(actor==='Bearer fixture-applicant'?f.applicant:f.other,
     body.p_release,body.p_receipt,body.p_confirm);
   return Response.json(result);
  }catch(error){
   if((error as {code?:string}).code!=='42501')throw error;
   return Response.json({code:'42501'},{status:403});
  }
 });
 async function confirm(token:string,releaseId=outputReceipt.releaseId,receiptId=f.receipt){
  const handle=createStorageMetadataAdapter((name,args)=>gateway.rpc(name,token,args),false,true);
  const body=JSON.stringify({releaseId,receiptId,confirm:true});
  const request=new Request(origin+'/api/v1/data-submissions/'+f.id+'/output-acknowledgment',{
   method:'POST',body,headers:{'content-type':'application/json','content-length':String(Buffer.byteLength(body))}
  });
  return (await handle(request,request.signal)).json();
 }
 await assert.rejects(confirm('fixture-other'),/ACCESS_DENIED/);
 await assert.rejects(confirm('fixture-applicant',randomUUID()),/ACCESS_DENIED/);
 await assert.rejects(confirm('fixture-applicant',outputReceipt.releaseId,randomUUID()),/ACCESS_DENIED/);
 assert.equal((await f.history()).workflow.outputReceipt.acknowledgedAt,null);
 const confirmed=await confirm('fixture-applicant');
 assert.equal(attempts,4);
 assert.deepEqual(confirmed,await f.history());
 assert.ok(confirmed.workflow.outputReceipt.acknowledgedAt);
 await f.staff('close',5);
 const replay=await confirm('fixture-applicant');
 assert.equal(replay.workflow.state,'closed');
 assert.deepEqual(replay.workflow.outputReceipt,confirmed.workflow.outputReceipt);
 assert.equal(await f.scalar("select count(*)::int v from tw_identity.audit where event='output_acknowledged'"),1);
});

// This fixture stops immediately before the migration so the failure path can
// verify the original function and rule without installing any later SQL.
test('an unrecognized default grant aborts receipt installation without changing prior rules',async t=>{
 const db=new PGlite();
 t.after(()=>db.close());
 await db.exec(`
  create role anon;
  create role authenticated;
  create role tw_attachment_service;
  create role tw_attachment_cleanup;
  create role service_role;
  create role unrelated;
  alter default privileges in schema public grant execute on functions to service_role,authenticated,anon,unrelated;
  create schema tw_identity;
  create table tw_identity.data_case_workflow(submission_id uuid,state text,decision text,closed_at timestamptz);
  create table tw_identity.approval_output_releases(submission_id uuid primary key);
  create table tw_identity.approval_output_rule_versions(policy text);
  insert into tw_identity.approval_output_rule_versions values ('status_only');
  create table tw_identity.data_submissions(id uuid);
  create function tw_identity.data_case_public_history(uuid) returns jsonb language sql as $$select '[]'::jsonb$$;
  create function tw_identity.data_case_state(p_id uuid) returns jsonb language sql as $$select '{"old":true}'::jsonb$$;
 `);
 const sql=readFileSync(new URL('../docs/sql/d2-output-acknowledgment-candidate.sql',import.meta.url),'utf8');
 await assert.rejects(db.exec(sql),/Unexpected receipt privilege/);
 await db.exec('rollback');
 const result=await db.query("select to_regclass('tw_identity.output_receipts') as receipts,tw_identity.data_case_state(null) as state");
 assert.deepEqual(result.rows,[{receipts:null,state:{old:true}}]);
 await db.exec('alter default privileges in schema public revoke execute on functions from unrelated');
 await db.exec(sql);
 const rules=await db.query('select * from tw_identity.approval_output_rule_versions');
 assert.deepEqual(rules.rows,[{policy:'status_only',require_acknowledgment:false}]);
});
