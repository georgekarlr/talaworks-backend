import test from 'node:test';
import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
const sql=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
test('workspace counts, permissions, read isolation, pagination and preferences',async()=>{
const db=new PGlite();
try{
await db.exec(`
create schema tw_identity;
create function tw_identity.actor() returns uuid language sql as $$select '00000000-0000-4000-8000-000000000009'::uuid$$;
create function tw_identity.require_data_processing() returns void language sql as $$select 1$$;
create function tw_identity.member_of(uuid,uuid) returns boolean language sql as $$select right($1::text,1) in ('1','2')$$;
create table tw_identity.notice_settings_v1(viewer uuid primary key,muted text[] not null default '{}');
create table tw_identity.notice_reads_v1(viewer uuid,notice_id text,primary key(viewer,notice_id));
create table tw_identity.notice_email_choices_v1(viewer uuid,topic text,primary key(viewer,topic));
create table tw_identity.notice_email_start_v1(verified_at timestamptz);
create function tw_identity.notice_feed_v1(a uuid)
returns table(key_id text,occurred timestamptz,audience text,category text,kind text,todo text,org uuid,grp uuid,sid uuid,group_name text,stage text,receipt_ref text,deadline timestamptz)
language sql as $$
 select lpad(i::text,64,'0'),now(),case when i<=2 then 'applicant' else 'staff' end,'messages','message',case when i=3 then 'review' end,
 ('00000000-0000-4000-8000-00000000000'||case when i=26 then '2' else '1' end)::uuid,a,a,'Permit','Renewal','abcd',null::timestamptz
 from generate_series(1,26) i
$$;
`);
await db.exec('begin;'+sql('docs/sql/action-center-workspaces.sql')+sql('tests/sql/action-center-workspaces.sql')+'rollback;');
}finally{await db.close()}
});
