import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';

test('owner cleanup scope and confirmation are rechecked and bytes stay charged',async()=>{
 const db=new PGlite();
 const [org,owner,other,group,submission,draft,destination,file,object,attempt]=Array.from({length:10},()=>randomUUID());
 const migration=readFileSync('docs/sql/owner-file-cleanup.sql','utf8');
 const cmd=(data:object)=>db.query<{v:any}>('select public.tw_owner_file_cleanup($1) v',[data]).then(r=>r.rows[0].v);
 const list={organizationId:org,action:'list'};
 const request={organizationId:org,action:'request',confirm:true,fileId:file,revision:3};
 try{
 await db.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;CREATE ROLE service_role;
 CREATE SCHEMA tw_identity;
 CREATE TABLE tw_identity.organizations(id uuid,owner_id uuid,status text);
 CREATE TABLE tw_identity.memberships(org_id uuid,principal_id uuid,status text);
 CREATE TABLE tw_identity.data_intake_gate(singleton boolean,attachment_cleanup_enabled boolean,managed_cleanup_worker_enabled boolean,staff_output_cleanup_worker_enabled boolean);
 CREATE TABLE tw_identity.approval_output_reservations(id uuid,draft_id uuid,destination_id uuid,attempt_id uuid,object_id uuid,generation text,expected_bytes bigint,committed_at timestamptz,released_at timestamptz,cleanup_key uuid,cleanup_requested_at timestamptz,multipart_cleanup_session_id uuid);
 CREATE TABLE tw_identity.approval_output_drafts(id uuid,author_id uuid,submission_id uuid,revision int);
 CREATE TABLE tw_identity.data_submissions(id uuid,org_id uuid,group_id uuid,status text,applicant_id uuid);
 CREATE TABLE tw_identity.data_case_workflow(submission_id uuid,state text,closed_at timestamptz);
 CREATE TABLE tw_identity.groups(id uuid,org_id uuid,name text);
 CREATE TABLE tw_identity.attachment_destinations(id uuid,org_id uuid,group_id uuid,mode text);
 CREATE TABLE tw_identity.approval_output_releases(draft_id uuid);
 CREATE TABLE tw_identity.multipart_upload_sessions(output_reservation_id uuid);
 CREATE TABLE tw_identity.storage_attempts_v2(attempt_id uuid,actor_id uuid,output_reservation_id uuid,output_draft_id uuid,submission_id uuid,object_id uuid,destination_id uuid,generation text,mode text,transfer_kind text,expected_bytes bigint,phase text,published_at timestamptz,cleaned_at timestamptz,recovery_frozen_at timestamptz,fingerprint text);
 CREATE FUNCTION tw_identity.actor() RETURNS uuid LANGUAGE sql AS $$ SELECT '${owner}'::uuid $$;
 CREATE FUNCTION tw_identity.storage_lock_budget_v2() RETURNS void LANGUAGE plpgsql AS $$ BEGIN RETURN; END $$;
 CREATE FUNCTION tw_identity.lock_output_draft(uuid) RETURNS void LANGUAGE plpgsql AS $$ BEGIN RETURN; END $$;
 CREATE FUNCTION tw_identity.physical_binding_matches(uuid,text,text) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
 CREATE FUNCTION tw_identity.request_output_cleanup(uuid,uuid,int) RETURNS void LANGUAGE sql AS $$ UPDATE tw_identity.approval_output_reservations SET cleanup_key=gen_random_uuid() WHERE id=$2 AND draft_id=$1 $$;
 INSERT INTO tw_identity.organizations VALUES ('${org}','${owner}','active');
 INSERT INTO tw_identity.memberships VALUES ('${org}','${owner}','active');
 INSERT INTO tw_identity.data_intake_gate VALUES(true,false,true,true);
 INSERT INTO tw_identity.approval_output_reservations VALUES ('${file}','${draft}','${destination}','${attempt}','${object}','generation',56,now());
 INSERT INTO tw_identity.approval_output_drafts VALUES ('${draft}','${owner}','${submission}',3);
 INSERT INTO tw_identity.data_submissions VALUES ('${submission}','${org}','${group}','submitted','${other}');
 INSERT INTO tw_identity.data_case_workflow VALUES ('${submission}','closed',now());
 INSERT INTO tw_identity.groups VALUES ('${group}','${org}','Test');
 INSERT INTO tw_identity.attachment_destinations VALUES ('${destination}','${org}','${group}','talaworks_managed');
 INSERT INTO tw_identity.storage_attempts_v2 VALUES ('${attempt}','${owner}','${file}','${draft}','${submission}','${object}','${destination}','generation','talaworks_managed','single',56,'stored',now(),null,null,'opaque');
 BEGIN;${migration} COMMIT;`);
 assert.equal((await cmd(list)).available,false);
 await assert.rejects(cmd(request),/offline/);
 await db.exec('update tw_identity.data_intake_gate set attachment_cleanup_enabled=true');
 assert.equal((await cmd(list)).files.length,1);
 await assert.rejects(cmd({...list,organizationId:randomUUID()}),/Owner/);
 await assert.rejects(cmd({...request,confirm:false}),/Invalid/);
 await assert.rejects(cmd({...request,revision:2}),/changed/);
 for(const change of [`update tw_identity.storage_attempts_v2 set actor_id='${other}'`,`update tw_identity.approval_output_drafts set author_id='${other}'`,
  `insert into tw_identity.approval_output_releases values ('${draft}')`,`update tw_identity.data_case_workflow set state='in_review'`,
  `update tw_identity.attachment_destinations set org_id='${other}'`,`update tw_identity.storage_attempts_v2 set recovery_frozen_at=now()`]){
   await db.exec('begin;'+change);
   assert.equal((await cmd(list)).files.length,0);
   await assert.rejects(cmd(request));
   await db.exec('rollback');
 }
 assert.equal((await cmd(request)).status,'pending');
 await assert.rejects(cmd(request),/changed/);
 assert.equal((await cmd(list)).files[0].pending,true);
 assert.equal((await db.query('select released_at from tw_identity.approval_output_reservations')).rows[0].released_at,null);
 }finally{await db.close();}
});

test('file review uses owner authorization and never sends the application key to the database',async()=>{
 const {subscriptionHandler}=await import('../deployment/subscriptions/subscription-handler.mjs');
 const origin='https://example.test',organizationId=randomUUID();
 const env={FRONTEND_ORIGIN:origin,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_SUBSCRIPTION_ADMIN_REVIEWED:'true',
 SUPABASE_URL:'https://tenant.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',TALAWORKS_B2_APPLICATION_KEY:'test-only',
 TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 let calls=0;
 const dispatch=subscriptionHandler({},async(url:string,init:RequestInit)=>{
  calls++;
  assert.equal(url,env.SUPABASE_URL+'/rest/v1/rpc/tw_owner_file_cleanup');
  assert.equal(JSON.stringify(init).includes('test-only'),false);
  assert.deepEqual(JSON.parse(String(init.body)),{p_input:{organizationId,action:'list'}});
  return Response.json({code:'42501'},{status:403});
 });
 const run=(action:string)=>dispatch(new Request('https://talaworks-api.ceintelly.com/api/v1/owner-storage',{
 method:'POST',headers:{origin,authorization:'Bearer synthetic-fixture-only-token','cf-connecting-ip':'192.0.2.1','content-type':'application/json','x-talaworks-contract':'2026-11-30.v1'},
 body:JSON.stringify({organizationId,action})}),env,{});
 assert.equal((await run('storageAccess')).status,400);
 assert.equal((await run('activate')).status,400);
 assert.equal((await run('list')).status,403);
 assert.equal(calls,1);
});
