import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {mkdtemp,writeFile,readFile,readdir,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {PGlite} from '@electric-sql/pglite';
import {openAttachmentVolume,parseVolumeBindings,volumeManifest} from '../src/storage/attachment-volume.ts';
import {ownerVolume} from '../src/storage/owner-volume.ts';
import {planMultipart,partGeometry} from '../src/storage/multipart-contract.ts';
import {readCommittedAttachment} from '../src/storage/attachment-download.ts';
import {prepareAttachmentRuntime} from '../src/storage/attachment-runtime.ts';
import {attachmentRuntimeConfig} from '../src/storage/attachment-runtime-config.ts';

const hash=(bytes:Buffer,alg='sha256')=>createHash(alg).update(bytes).digest('hex');
const destinationId=randomUUID(),volumeId=randomUUID(),objectId=randomUUID(),sessionId=randomUUID();
const config={destinationId,volumeId,root:'/fixture'};
test('standalone registry requires an exact binding and rejects HTTP sessions for disk',async t=>{
 const db=new PGlite();
 t.after(()=>db.close());
 const original=await readFile('docs/sql/d2-managed-binding-candidate.sql','utf8');
 const prior=original.slice(original.indexOf('create function tw_identity.physical_binding_matches'),original.indexOf('create or replace function tw_identity.runtime_destination_registered'));
 const central=await readFile('docs/sql/central-managed-bucket.sql','utf8');
 const binding=central.slice(central.indexOf('CREATE FUNCTION tw_attachment_http_private.check_central_binding_v1()'),central.indexOf('-- The existing routine still'));
 const migration=await readFile('docs/sql/standalone-attachment-volumes.sql','utf8');
 const fp=volumeManifest(config).fingerprint,b2=randomUUID();
 await db.exec(`CREATE SCHEMA tw_identity; CREATE ROLE tw_attachment_api_login;
 CREATE SCHEMA tw_attachment_http_private;
 CREATE TABLE tw_attachment_http_private.managed_bucket_v1(singleton boolean,account_id text,bucket_id text);
 INSERT INTO tw_attachment_http_private.managed_bucket_v1 VALUES(true,'account','bucket');
 CREATE TABLE tw_identity.attachment_destinations(id uuid,mode text,enabled boolean default false,verified_at timestamptz,org_id uuid default gen_random_uuid());
 CREATE TABLE tw_identity.byos_destination_bindings(destination_id uuid,provider text,fingerprint text);
 CREATE TABLE tw_identity.managed_destination_bindings(destination_id uuid,provider text check(provider='b2_native_v4'),fingerprint text);
 CREATE FUNCTION tw_identity.guard() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'immutable'; END $$;
 CREATE TRIGGER managed_binding_immutable BEFORE UPDATE ON tw_identity.managed_destination_bindings FOR EACH ROW EXECUTE FUNCTION tw_identity.guard();
 ${prior}
 INSERT INTO tw_identity.attachment_destinations(id,mode) VALUES ('${destinationId}','talaworks_managed'),('${b2}','talaworks_managed');
 INSERT INTO tw_identity.managed_destination_bindings VALUES ('${b2}','b2_native_v4','old');
 ${binding}
 ${migration}
 GRANT USAGE ON SCHEMA tw_identity TO tw_attachment_api_login;`);
 const provision=()=>db.query("INSERT INTO tw_identity.managed_destination_bindings VALUES ($1,'posix_volume_v1',$2)",[destinationId,fp]);
 await db.exec(`SET tw.provision_volume_id='${volumeId}'`);
 await assert.rejects(provision(),/Standalone storage unavailable/);
 await db.exec(`ALTER ROLE tw_attachment_api_login LOGIN; SET tw.provision_volume_id='${randomUUID()}'`);
 await assert.rejects(provision(),/Invalid standalone binding/);
 await db.exec(`SET tw.provision_volume_id='${volumeId}'`);
 await provision();
 await assert.rejects(db.query("INSERT INTO tw_identity.managed_destination_bindings VALUES ($1,'b2_native_v4',$2)",[b2,fp]),/bucket or organization/);
 await db.exec(`INSERT INTO tw_identity.managed_destination_bindings
   SELECT id,'b2_native_v4',encode(sha256(convert_to('["b2-native-v4-managed","'||id::text||'","account","bucket","org-'||org_id::text||'/'||id::text||'/"]','UTF8')),'hex')
   FROM tw_identity.attachment_destinations WHERE id='${b2}'`);
 const match=async(id:string,value:string)=>(await db.query("SELECT tw_identity.physical_binding_matches($1,'talaworks_managed',$2) ok",[id,value])).rows[0].ok;
 assert.equal(await match(destinationId,fp),false);
 assert.equal(await match(b2,'old'),true);
 await db.exec('SET SESSION AUTHORIZATION tw_attachment_api_login');
 assert.equal(await match(destinationId,fp),true);
 assert.equal(await match(destinationId,volumeManifest({...config,volumeId:randomUUID()}).fingerprint),false);
 assert.equal(await match(b2,fp),false);
});
test('disk configuration rejects duplicate IDs, mixed providers and missing review',async()=>{
 assert.throws(()=>parseVolumeBindings([config,config]));
 assert.throws(()=>parseVolumeBindings([{...config,root:'relative'}]));
 assert.throws(()=>parseVolumeBindings([{...config,key:'ignored'}]));
 assert.throws(()=>parseVolumeBindings([config,{...config,destinationId:randomUUID(),root:'/second'}]));
 const env={SUPABASE_URL:'https://abcdefghijklmnopqrst.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',
  TALAWORKS_ATTACHMENT_DB_PASSWORD_FILE:'password',TALAWORKS_ATTACHMENT_DB_CA_FILE:'ca',TALAWORKS_ATTACHMENT_VOLUME_FILE:'mapped',
  ...Object.fromEntries(['ATTACHMENT_TRANSFER_ENABLED','ATTACHMENT_RUNTIME_REVIEWED','GROUP_DIRECTORY_ENABLED','GROUP_INTAKE_SETTINGS_ENABLED','DATA_INTAKE_ENABLED','DATA_PROCESSING_ENABLED','ATTACHMENT_PLANNING_ENABLED','FILE_LIFECYCLE_ENABLED','ATTACHMENT_VOLUME_REVIEWED'].map(k=>['TALAWORKS_'+k,'true']))};
 const read=(p:string)=>p==='ca'?'-----BEGIN CERTIFICATE-----':p==='password'?'x'.repeat(25):JSON.stringify([config]);
 assert.deepEqual(attachmentRuntimeConfig(env,read)?.volumes,[config]);
 for(const extra of [{TALAWORKS_ATTACHMENT_VOLUME_REVIEWED:'false'},{TALAWORKS_ATTACHMENT_DESTINATIONS_FILE:'b2'},{TALAWORKS_BYOS_RUNTIME_ENABLED:'true'}])assert.throws(()=>attachmentRuntimeConfig({...env,...extra},read));
 assert.equal(await prepareAttachmentRuntime({TALAWORKS_ATTACHMENT_VOLUME_FILE:'missing'}),null);
});
test('multipart survives a restart and lost acknowledgments, with no cross-session or owner reads',async t=>{
 const root=await mkdtemp(join(tmpdir(),'tw-parts-'));
 t.after(()=>rm(root,{recursive:true,force:true}));
 await writeFile(join(root,'.talaworks-volume'),volumeId,{mode:0o600});
 const disk=()=>openAttachmentVolume({...config,root});
 const signal=AbortSignal.timeout(30000);
 const data=Buffer.alloc(5_000_008,8);
 const target={...planMultipart(data.length,5_000_000),destinationId,objectId,sessionId,expiresAt:Date.now()+60000,sha256:hash(data)};
 const intents=[1,2].map(n=>{
  const g=partGeometry(target,n),b=data.subarray(g.offset,g.offset+g.bytes);
  return {...g,sha1:hash(b,'sha1'),sha256:hash(b)};
 });
 const {multipart}=await disk();
 const ref=await multipart.start(target,signal);
 assert.deepEqual(await (await disk()).multipart.reconcileStart(target,signal),ref);
 await assert.rejects(multipart.start(target,signal));
 await assert.rejects(multipart.reconcileFinished(target,ref,signal));
 for(const i of intents){
  const chunk=data.subarray(i.offset,i.offset+i.bytes);
  await assert.rejects(multipart.uploadPart(target,ref,i,Buffer.alloc(i.bytes),signal));
  const evidence=await multipart.uploadPart(target,ref,i,chunk,signal);
  await assert.rejects(multipart.uploadPart(target,ref,i,chunk,signal));
  assert.deepEqual(await (await disk()).multipart.reconcilePart(target,ref,i,signal),evidence);
 }
 await assert.rejects(multipart.finish(target,ref,[...intents].reverse(),signal));
 const done=await multipart.finish(target,ref,intents,signal);
 const restarted=await disk();
 assert.deepEqual(await restarted.multipart.reconcileFinished(target,ref,signal),done);
 const wrong={...target,sessionId:randomUUID()};
 await assert.rejects(restarted.multipart.reconcileFinished(wrong,{objectId,providerId:objectId+'.'+wrong.sessionId+'.'+target.sha256},signal));
 assert.equal((await readdir(root)).length,2);
 const owner=(await ownerVolume(root,volumeId)).resolve(destinationId,{volume:volumeId});
 assert.equal(await owner.recoverVersion(objectId,signal),null);
 const download={...done,destinationId,submissionId:randomUUID(),attachmentId:randomUUID(),bytes:data.length,sha256:target.sha256,mime:'application/pdf' as const};
 let checks=0;
 const file=await readCommittedAttachment(async()=>{checks++;return download},()=>restarted.store,signal);
 assert.equal(checks,2);assert.deepEqual(file.bytes,data);
 await assert.rejects(readCommittedAttachment(async()=>++checks===3?download:{...download,attachmentId:randomUUID()},()=>restarted.store,signal));
 assert.equal('removeAndVerifyAbsent' in restarted.store,false);
});
