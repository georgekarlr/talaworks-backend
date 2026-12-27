import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {randomUUID as id} from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');

test('reusing a rejected applicant file protects its physical reservation until last use',async()=>{
 const db=new PGlite(),o=id(),g=id(),citizen=id(),old=id(),draft=id(),slot=id(),res=id(),doc=id(),destination=id();
 const sql=read('docs/sql/rejected-file-reuse.sql');
 const query=async q=>(await db.query(q)).rows[0]?.v;
 const due=()=>query("select tw_identity.retention_due_v1('"+res+"') v");
 const change=(unlink,bytes=1000)=>db.exec(`select tw_identity.link_file_v1(s,
  '[{"slotId":"${slot}","maxBytes":${bytes},"maxFiles":1,"allowedMimeTypes":["application/pdf"]}]',
  '${doc}',${unlink}) from tw_identity.data_submissions s where s.id='${draft}'`);
 try{
  await db.exec(read('tests/fixtures/connected-outcomes.sql')+`begin;
    set test.actor='${citizen}';
    alter table tw_identity.data_submissions add retry_of uuid;
    alter table tw_identity.attachment_reservations add primary key(id),add org_id uuid,add group_id uuid,
      add rule_version int,add applicant_id uuid,add destination_id uuid,add expected_bytes bigint,add expected_mime text;
    alter table tw_identity.committed_attachments add id uuid;
    create table tw_identity.storage_attempts_v2(applicant_reservation_id uuid,mode text,published_at timestamptz,
      cleaned_at timestamptz,recovery_frozen_at timestamptz);
    create table tw_identity.document_edits_v1(old_id uuid,switched_at timestamptz,observed_at timestamptz);
    create unique index document_edits_switch_v1 on tw_identity.document_edits_v1(old_id);
    `+sql.split("select pg_temp.tw_patch('my_attachment_readiness'")[0]+
    sql.slice(sql.indexOf('-- A live reference'),sql.indexOf('-- Cron only'))+`
    insert into tw_identity.groups values('${o}','${g}','active',gen_random_uuid(),'Group');
    insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,status,rule_version,retry_of)
     values('${old}','${o}','${g}','${citizen}','submitted',1,null),('${draft}','${o}','${g}','${citizen}','draft',2,'${old}');
    insert into tw_identity.data_case_workflow values('${old}','closed','rejected',now()-interval '3 days');
    insert into tw_identity.attachment_destinations values('${o}','${g}','${destination}','talaworks_managed',true,now());
    insert into tw_identity.attachment_rule_versions values('${o}','${g}',2,'[]','talaworks_managed','${destination}');
    insert into tw_identity.attachment_reservations values('${res}','${old}','${slot}',null,null,'${o}','${g}',1,'${citizen}','${destination}',500,'application/pdf');
    insert into tw_identity.committed_attachments values('${res}','${doc}');
    insert into tw_identity.storage_attempts_v2 values('${res}','talaworks_managed',now(),null,null);
    commit;`);
  assert.equal(await due(),false);
  await db.exec(`insert into tw_identity.rejected_retention_v1 values('${o}','${g}',1,now()-interval '2 days',gen_random_uuid())`);
  assert.equal(await due(),true);
  await assert.rejects(change(false,400));
  await change(false);
  await assert.rejects(change(false));
  assert.equal(await due(),false);
  assert.equal(await query(`select rule_version v from tw_identity.receipt_files_v1('${draft}')`),2);
  assert.equal(await query('select count(*)::int v from tw_identity.attachment_reservations'),1);
  await assert.rejects(db.exec('update tw_identity.attachment_reservations set cleanup_requested_at=now()'));
  await change(true);
  assert.equal(await due(),false);
  await change(false);
  await db.exec(`update tw_identity.data_submissions set status='submitted' where id='${draft}'`);
  assert.equal(await due(),false);
  await db.exec(`insert into tw_identity.data_case_workflow values('${draft}','closed','approved',now()-interval '2 days')`);
  assert.equal(await due(),false);
  await db.exec(`update tw_identity.data_case_workflow set decision='rejected' where submission_id='${draft}'`);
  assert.equal(await due(),true);
 }finally{await db.close();}
});
