import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {PGlite} from '@electric-sql/pglite';

test('operations query distinguishes stalled work from accepted mail and published files',async t=>{
 const db=new PGlite();t.after(()=>db.close());
 const sql=await readFile('docs/sql/workflow-health.sql','utf8');
 const snapshot=async()=> (await db.query(sql)).rows[0].alerts;
 await db.exec(`
 CREATE SCHEMA tw_identity;
 CREATE SCHEMA tw_attachment_http_private;
 CREATE TABLE tw_identity.notice_email_start_v1(singleton boolean,last_failure text,verified_at timestamptz,check_after timestamptz);
 CREATE TABLE tw_identity.notice_email_jobs_v1(state text,next_at timestamptz);
 CREATE TABLE tw_identity.storage_attempts_v2(cleaned_at timestamptz,recovery_frozen_at timestamptz,published_at timestamptz,expires_at timestamptz);
 CREATE TABLE tw_attachment_http_private.owner_files_v1(state text,created_at timestamptz);`);
 assert.deepEqual(await snapshot(),['mail_verification']);
 await db.exec(`
 INSERT INTO tw_identity.notice_email_start_v1 VALUES(true,NULL,now(),now()+interval '24 hours');
 INSERT INTO tw_identity.notice_email_jobs_v1 VALUES('accepted',now()),('pending',now());
 INSERT INTO tw_identity.storage_attempts_v2 VALUES(NULL,NULL,now(),now()-interval '1 day');
 INSERT INTO tw_attachment_http_private.owner_files_v1 VALUES ('pending',now());`);
 assert.deepEqual(await snapshot(),[]);
 await db.exec(`
 UPDATE tw_identity.notice_email_start_v1 SET last_failure='smtp';
 INSERT INTO tw_identity.notice_email_jobs_v1 VALUES('uncertain',now()),('sending',now()-interval '20 minutes');
 INSERT INTO tw_identity.storage_attempts_v2 VALUES(NULL,now(),NULL,now());
 INSERT INTO tw_attachment_http_private.owner_files_v1 VALUES('pending',now()-interval '20 minutes'),('deleting',now());`);
 assert.deepEqual(await snapshot(),['mail_delayed','mail_delivery_review','mail_verification','owner_deletion_review','owner_pending','storage_recovery']);
 await db.exec(`
 UPDATE tw_identity.notice_email_start_v1 SET last_failure=NULL;
 UPDATE tw_identity.notice_email_jobs_v1 SET state='accepted';
 UPDATE tw_identity.storage_attempts_v2 SET cleaned_at=now();
 UPDATE tw_attachment_http_private.owner_files_v1 SET state='removed';`);
 assert.deepEqual(await snapshot(),[]);
});
