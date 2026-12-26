import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';
import {randomUUID} from 'node:crypto';

test('paused setup, Manila window, cancellation, last receipt and version reset',async()=>{
 const db=new PGlite();
 const org=randomUUID(),group=randomUUID();
 const migration=readFileSync(new URL('../docs/sql/group-intake-policy.sql',import.meta.url),'utf8');
 try{
 await db.exec(`
 create role anon; create role authenticated; create role service_role;
 create schema tw_identity; create schema cron;
 create function cron.schedule(text,text,text) returns int language sql as 'select 1';
 create table tw_identity.groups(org_id uuid,id uuid,revision int,status text,primary key(org_id,id));
 insert into tw_identity.groups values('${org}','${group}',1,'paused');
 create table tw_identity.intake_rule_versions(org_id uuid, group_id uuid,version int);
 insert into tw_identity.intake_rule_versions values('${org}','${group}',1);
 create table tw_identity.data_submissions(org_id uuid,group_id uuid,rule_version int,status text,submitted_at timestamptz,id int);
 create table tw_identity.audit(actor_id uuid,org_id uuid,event text,target_id uuid,group_revision int);
 create function tw_identity.actor() returns uuid language sql as $$select gen_random_uuid()$$;
 create function tw_identity.group_directory_lock(uuid,uuid) returns void language sql as $$select$$;
 create function tw_identity.group_directory_summary(o uuid,i uuid,a uuid) returns jsonb language sql as $$
 select jsonb_build_object('myRole',coalesce(current_setting('test.preset',true),'Owner'),'revision',revision,'status',status) from tw_identity.groups where org_id=o and id=i $$;
 create function tw_identity.native_applicant_eligible(p_org uuid,p_group uuid) returns boolean language sql as $$
 select exists(select from tw_identity.groups g where g.org_id=p_org and g.id=p_group and g.status='active') $$;
 begin;
 ${migration}
 commit;`);
 async function value(sql:string){return (await db.query<{v:unknown}>('select '+sql+' as v')).rows[0].v;}
 async function policy(n?:number,p?:object){
  const arg=JSON.stringify({action:p?'save':'read',organizationId:org,groupId:group,expectedRevision:n,policy:p});
  return (await db.query<{v:{revision:number;received:number;policy:object}}>('select public.tw_intake_policy_v1($1::jsonb) as v',[arg])).rows[0].v;
 }
 const groupStatus=()=>value('(select status from tw_identity.groups)');
 const eligible=()=>value(`tw_identity.native_applicant_eligible('${org}','${group}')`);
 const open="update tw_identity.groups set status='active'";
 const pause="update tw_identity.groups set status='paused'";
 const draft=(i:number)=>`insert into tw_identity.data_submissions values('${org}','${group}',1,'draft',null,${i})`;
 const submit=(i:number)=>"update tw_identity.data_submissions set status='submitted',submitted_at=now() where id="+i;
 assert.deepEqual((await policy()).policy,{mode:'always'});
 assert.equal(await value("has_function_privilege('anon','public.tw_intake_policy_v1(jsonb)','execute')"),false);
 await db.exec("set test.preset='Staff'");await assert.rejects(policy(),/Access denied/);
 await db.exec("set test.preset='Manager'");
 await assert.rejects(policy(2,{mode:'always'}),/Refresh/);
 await assert.rejects(policy(1,{mode:'limited',maximum:0}),/Invalid/);
 await assert.rejects(policy(1,{mode:'scheduled',opens:'2099-05-01T08:00',closes:'2099-05-01T08:00'}),/Invalid/);
 const schedule={mode:'scheduled',opens:'2099-05-01T08:00',closes:'2099-05-02T08:00'};
 assert.deepEqual((await policy(1,schedule)).policy,schedule);
 assert.equal(await groupStatus(),'paused');
 assert.equal(await value("(select starts_at='2099-05-01T00:00Z'::timestamptz from tw_identity.intake_policy_v1)"),true);
 await db.exec(open);assert.equal(await eligible(),false);
 await assert.rejects(db.exec(draft(1)),/Intake closed/);
 await assert.rejects(policy(2,{mode:'always'}),/Refresh/);
 await db.exec(pause);
 await db.exec("update tw_identity.intake_policy_v1 set starts_at=now()-interval '2 hours',ends_at=now()+interval '5 minutes';select tw_identity.close_scheduled_intake_v1()");
 assert.equal(await eligible(),false);
 await db.exec(open);assert.equal(await eligible(),true);
 await db.exec(draft(1));await db.exec("update tw_identity.intake_policy_v1 set ends_at=now()");
 assert.equal(await eligible(),false);
 await assert.rejects(db.exec(submit(1)),/Intake closed/);
 await db.exec("select tw_identity.close_scheduled_intake_v1()");
 assert.equal(await groupStatus(),'paused');await assert.rejects(db.exec(open),/closed/);
 await policy(3,{mode:'limited',maximum:2});await db.exec(open);
 await db.exec(draft(2)+';'+draft(3));assert.equal((await policy()).received,0);
 await db.exec(submit(1));await db.exec(submit(1));assert.equal((await policy()).received,1);
 await db.exec(pause+';'+open);
 await db.exec('begin;'+submit(2)+';rollback');assert.equal((await policy()).received,1);
 const last=await Promise.allSettled([db.exec(submit(2)),db.exec(submit(3))]);
 assert.equal(last.filter(x=>x.status==='fulfilled').length,1);
 assert.equal((await policy()).received,2);assert.equal(await groupStatus(),'paused');
 await db.exec("update tw_identity.data_submissions set status='approved' where id=1");
 await assert.rejects(db.exec(open),/limit reached/);
 await db.exec(`insert into tw_identity.intake_rule_versions values('${org}','${group}',2)`);
 assert.equal((await policy()).received,0);
 await policy(5,{mode:'always'});await db.exec(open);assert.equal(await eligible(),true);
 }finally{await db.close();}
});
