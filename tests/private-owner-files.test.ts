import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID,randomBytes,createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';
import {pgcrypto} from '@electric-sql/pglite/contrib/pgcrypto';
import {privateOwnerFiles} from '../src/workers/private-owner-files.ts';
const migration=readFileSync('docs/sql/private-owner-files.sql','utf8');
test('private owner storage with real SQL, simulated identity and private B2',async()=>{
 const db=new PGlite({extensions:{pgcrypto}});
 const [org,otherOrg,owner,other,session]=Array.from({length:5},()=>randomUUID());
 let actor=owner,broken=false,corrupt=false,extra=false,offline=false,paid=true;
 const proof=randomBytes(32).toString('hex');
 const env:any={FRONTEND_ORIGIN:'https://app.test',TALAWORKS_B2_KEY_ID:'id',TALAWORKS_B2_APPLICATION_KEY:'x'.repeat(32),
  TALAWORKS_B2_BUCKET_PIN:createHash('sha256').update('acct:bucket:talaworks-production').digest('hex'),
  TALAWORKS_OWNER_FILE_PROOF:proof,SUPABASE_URL:'https://test.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',
  TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_STORAGE_RATE_LIMITER:{limit:async()=>({success:true})}};
 try{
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
 const objects=new Map<string,{data:Buffer,name:string}>();
 let replay:any,provider=0,deletes=0;
 const dbcall=async(b:any)=>(await db.query('select public.tw_personal_storage($1,$2) as result',[b.p_body,b.p_mac])).rows[0].result;
 const http:typeof fetch=async(input,init)=>{
  const url=new URL(String(input)),method=url.pathname.split('/').at(-1);
  assert.equal(init?.redirect,'manual');
  if(method==='tw_personal_storage'){
   replay=JSON.parse(String(init?.body));
   await db.exec(`SET test.actor='${actor}';SET test.paid='${paid}'`);
   try{return Response.json(await dbcall(replay));}
   catch(e:any){if(!['42501','23514','40001'].includes(e.code))console.error(e.message,e.where);return Response.json({code:e.code},{status:403});}
  }
  provider++;
  const b=typeof init?.body==='string'?JSON.parse(init.body):{},h=new Headers(init?.headers);
  const bucketId='bucket',accountId='acct';
  if(method==='b2_authorize_account')return Response.json({authorizationToken:'token',accountId,apiInfo:{storageApi:{
   apiUrl:'https://api004.backblazeb2.com',downloadUrl:'https://f004.backblazeb2.com',allowed:{buckets:[{id:bucketId}],namePrefix:null,
   capabilities:['listFiles','readFiles','writeFiles','deleteFiles','listBuckets','extra']}}}});
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId,accountId,bucketType:'allPrivate',bucketName:'talaworks-production'}]});
  if(method==='b2_get_upload_url')return Response.json({bucketId,authorizationToken:'upload',uploadUrl:'https://pod-01.backblaze.com/b2api/v4/b2_upload_file?bucket=bucket&cvt=test'});
  if(method==='b2_upload_file'){
   if(offline)throw Error();
   const name=decodeURIComponent(h.get('x-bz-file-name')!),fileId=randomUUID(),data=Buffer.from(init!.body as Uint8Array);
   assert(name.startsWith('own-'+org+'/'+org+'/'));objects.set(fileId,{name,data});
   if(broken)throw Error();
   return Response.json({bucketId,fileId,fileName:name,action:'upload',contentLength:data.length,contentSha1:h.get('x-bz-content-sha1')});
  }
  if(method==='b2_download_file_by_id'){
   const id=url.searchParams.get('fileId')!,f=objects.get(id)!;
   return new Response(corrupt?Buffer.alloc(f.data.length):f.data,{headers:{'x-bz-file-id':id,'x-bz-file-name':f.name,'content-length':String(f.data.length)}});
  }
  if(method==='b2_list_file_versions'){
   const files=Array.from(objects).filter(([,f])=>f.name===b.prefix).map(([fileId,f])=>({fileName:f.name,fileId,bucketId,action:'upload'}));
   return Response.json({files:extra?[...files,...files]:files,nextFileName:null,nextFileId:null});
  }
  if(method==='b2_list_unfinished_large_files')return Response.json({files:[],nextFileId:null});
  if(method==='b2_delete_file_version'){
   assert.deepEqual(Object.keys(b).sort(),['fileId','fileName']);assert.equal(objects.get(b.fileId)?.name,b.fileName);
   deletes++;objects.delete(b.fileId);if(broken)throw Error();return Response.json(b);
  }
  throw Error();
 };
 const run=async(action:string,params:any={},expected=200)=>{
  const binary=action==='upload',body=binary?'test data'.slice(0,8):JSON.stringify({action,organizationId:org,...params});
  const r=await privateOwnerFiles(new Request('https://talaworks-api.ceintelly.com/api/v1/private-owner-files',{method:'POST',body,headers:{
   origin:env.FRONTEND_ORIGIN,'cf-connecting-ip':'127.0.0.1','x-talaworks-contract':'2026-11-30.v1',
   'content-length':String(body.length),'content-type':binary?'application/octet-stream':'application/json',
   'x-tala-organization':params.organizationId||org,'x-tala-format':'txt',
   authorization:'Bearer header.'+Buffer.from(JSON.stringify({sub:actor,session_id:session})).toString('base64url')+'.sign'
  }}),env,http);
  const output=await r.text();assert.equal(r.status,expected,output);
  return r.ok&&action==='download'?output:JSON.parse(output);
 };
 assert.equal((await run('list')).usedBytes,'0');
 await assert.rejects(dbcall(replay));await assert.rejects(dbcall({...replay,p_mac:'0'.repeat(64)}));
 await run('upload',{organizationId:otherOrg},403);assert.equal(provider,0);
 const {id}=await run('upload');assert(id);assert.equal(objects.size,1);
 await run('upload',{},409);
 await assert.rejects(db.exec(`UPDATE tw_identity.attachment_destinations SET quota_bytes=5`));
 assert.equal((await run('list')).usedBytes,'8');
 assert.equal(await run('download',{id}),'test dat');
 corrupt=true;await run('download',{id},503);corrupt=false;
 const before=provider;actor=other;await run('list',{},403);
 await run('download',{organizationId:otherOrg,id},403);await run('delete',{id,confirm:true},403);
 actor=owner;await run('delete',{id},400);await run('finish',{id},400);
 paid=false;await run('upload',{},403);await run('download',{id},403);paid=true;
 assert.equal(provider,before);extra=true;await run('delete',{id,confirm:true},503);assert.equal(deletes,0);
 extra=false;broken=true;await run('delete',{id,confirm:true},503);assert.equal((await run('list')).usedBytes,'8');
 broken=false;await run('delete',{id,confirm:true});assert.equal(deletes,1);assert.equal((await run('list')).usedBytes,'0');
 await run('download',{id},403);
 for(const missing of [true,false]){
  broken=true;offline=missing;await run('upload',{},503);broken=offline=false;
  const entry=(await run('list')).files[0];
  await run('recover',{id:entry.id},409);
  await db.exec("UPDATE tw_attachment_http_private.owner_files_v1 SET created_at=now()-interval '20 minutes' WHERE state='pending'");
  assert.equal((await run('recover',{id:entry.id})).status,missing?'removed':'stored');
 }
 }finally{await db.close();}
});
