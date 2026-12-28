import type {TestContext} from 'node:test';
import {randomUUID,randomBytes,createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';
import {pgcrypto} from '@electric-sql/pglite/contrib/pgcrypto';
const migration=['private-owner-files','owner-storage-portability'].map(name=>readFileSync(new URL('../../docs/sql/'+name+'.sql',import.meta.url),'utf8')).join('\n');
export async function ownerDatabase(t:TestContext){
 const db=new PGlite({extensions:{pgcrypto}});
 const [org,otherOrg,owner,other,session]=Array.from({length:5},()=>randomUUID());

 const proof=randomBytes(32).toString('hex');
 const env:any={FRONTEND_ORIGIN:'https://app.test',TALAWORKS_B2_KEY_ID:'id',TALAWORKS_B2_APPLICATION_KEY:'x'.repeat(32),
  TALAWORKS_B2_BUCKET_PIN:createHash('sha256').update('acct:bucket:talaworks-production').digest('hex'),
  TALAWORKS_OWNER_FILE_PROOF:proof,SUPABASE_URL:'https://test.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',
  TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_STORAGE_RATE_LIMITER:{limit:async()=>({success:true})}};
 t.after(()=>db.close());
 await db.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;CREATE ROLE service_role;
 CREATE SCHEMA extensions;CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
 CREATE SCHEMA tw_identity;CREATE SCHEMA tw_attachment_http_private;CREATE SCHEMA tw_billing_private;CREATE SCHEMA auth;
 CREATE TABLE tw_identity.organizations(id uuid PRIMARY KEY,owner_id uuid,status text);
 CREATE TABLE tw_identity.principals(id uuid PRIMARY KEY);
 CREATE TABLE tw_identity.memberships(org_id uuid,principal_id uuid,status text);
 CREATE TABLE tw_identity.organization_database_quota_v1(org_id uuid,additional_gb int);
 CREATE TABLE tw_identity.attachment_destinations(id uuid,org_id uuid,quota_bytes bigint,mode text);
 CREATE TABLE tw_attachment_http_private.managed_bucket_v1(account_id text,bucket_id text,bucket_name text,singleton boolean);
 INSERT INTO tw_attachment_http_private.managed_bucket_v1 VALUES('acct','bucket','talaworks-production',true);
 CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('session_id','${session}') $$;
 CREATE FUNCTION tw_identity.actor() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.actor')::uuid $$;
 CREATE FUNCTION tw_billing_private.paid_managed_bytes_v3(uuid,int) RETURNS bigint LANGUAGE sql AS $$ SELECT CASE WHEN current_setting('test.paid')='true' THEN 12 END $$;
 INSERT INTO tw_identity.principals VALUES('${owner}'),('${other}');
 INSERT INTO tw_identity.organizations VALUES('${org}','${owner}','active'),('${otherOrg}','${other}','active');
 INSERT INTO tw_identity.memberships VALUES('${org}','${owner}','active'),('${org}','${other}','active'),('${otherOrg}','${other}','active');
 INSERT INTO tw_identity.organization_database_quota_v1 VALUES('${org}',0),('${otherOrg}',0);
 INSERT INTO tw_identity.attachment_destinations VALUES(gen_random_uuid(),'${org}',4,'talaworks_managed');
 ${migration}
 INSERT INTO tw_attachment_http_private.owner_file_key_v1 VALUES(true,decode('${proof}','hex'));`);
 return {env,db,org,otherOrg,owner,other,session};
}
