import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';
import {randomUUID} from 'node:crypto';
import {intakePolicy} from '../src/workers/intake-policy.ts';

test('isolated form design requires a paused, managed group and both current revisions',async()=>{
 const db=new PGlite(),actor=randomUUID(),organizationId=randomUUID(),groupId=randomUUID();
 const migration=readFileSync(new URL('../docs/sql/group-form-designer.sql',import.meta.url),'utf8');
 try{
 await db.exec(`
 create role anon;create role authenticated;create role service_role;
 create schema tw_identity;
 create table tw_identity.principals(id uuid primary key);
 insert into tw_identity.principals values('${actor}');
 create table tw_identity.groups(org_id uuid,id uuid,revision int,status text,primary key(org_id,id));
 insert into tw_identity.groups values('${organizationId}','${groupId}',2,'paused');
 create table tw_identity.audit(actor_id uuid,org_id uuid,event text,target_id uuid,group_revision int);
 create function tw_identity.actor() returns uuid language sql as $$select '${actor}'::uuid$$;
 create function tw_identity.group_directory_lock(uuid,uuid) returns void language sql as $$select$$;
 create function tw_identity.group_directory_summary(o uuid,i uuid,a uuid) returns jsonb language sql as $$
 select jsonb_build_object('myRole',current_setting('test.preset',true),'revision',revision,'status',status) from tw_identity.groups where org_id=o and id=i $$;
 begin;
 ${migration}
 commit;set test.preset='Owner';`);
 const read={action:'read',organizationId,groupId,groupRevision:2};
 const save={...read,action:'save',expectedRevision:0,definition:{format:'ordered-v1',forms:[{title:'Example'}]}};
 const run=async(input:object)=>(await db.query<{v:{revision:number;definition:object}}>(
  'select public.tw_form_design_v1($1::jsonb) v',[JSON.stringify(input)])).rows[0].v;
 assert.equal((await run(read)).definition,null);
 await assert.rejects(run({...save,groupRevision:1}),/Refresh group/);
 await assert.rejects(run({...save,definition:{format:'bad'}}),/Invalid design/);
 assert.equal((await run(save)).revision,1);
 await assert.rejects(run(save),/Refresh design/);
 assert.deepEqual((await run(read)).definition,save.definition);
 await db.exec("set test.preset='Staff'");
 await assert.rejects(run(read),/Access denied/);
 await assert.rejects(run({...save,expectedRevision:1}),/Access denied/);
 await db.exec("set test.preset='Manager'");
 assert.equal((await run({...save,expectedRevision:1})).revision,2);
 assert.deepEqual((await db.query('select revision,status from tw_identity.groups')).rows,[{revision:2,status:'paused'}]);
 const env={FRONTEND_ORIGIN:'https://example.org',SUPABASE_URL:'https://test.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',
  TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
  TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',
  TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
 const result=await intakePolicy(new Request('https://talaworks-api.ceintelly.com/api/v1/form-design',{method:'POST',
  headers:{origin:env.FRONTEND_ORIGIN,'content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',
   authorization:'Bearer '+randomUUID(),'cf-connecting-ip':'192.0.2.1'},body:JSON.stringify(read)}),env,async(url,opts)=>{
    assert.equal(url,env.SUPABASE_URL+'/rest/v1/rpc/tw_form_design_v1');
    return Response.json(await run(JSON.parse(String(opts?.body)).p_input));
  });
 assert.equal(result.status,200);
 await db.exec("update tw_identity.groups set status='active'");
 await assert.rejects(run({...save,expectedRevision:2}),/Access denied/);
 }finally{await db.close();}
});
