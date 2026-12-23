// Disposable PostgreSQL simulation. Authorization and cleanup use the repository
// SQL with synthetic actors, group membership, private objects and provider responses.
import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {parseDownloadTarget,readCommittedAttachment} from '../src/storage/attachment-download.ts';
import {reconcileAttachmentRemoval} from '../src/storage/attachment-cleanup.ts';
import {projectAttachmentStatus} from '../src/workers/storage-metadata-adapter.ts';
import {createB2RemovalStore} from '../src/storage/b2-private-store.ts';

const {PGlite}=createRequire(import.meta.url)(process.env.TALAWORKS_TEST_PGLITE||'@electric-sql/pglite');
const db=new PGlite();
const query=async(sql,args=[])=> (await db.query(sql,args)).rows;
const value=async(sql,args)=> (await query(sql,args))[0].v;
function functions(file,...names){
 const source=readFileSync(new URL('../docs/sql/'+file+'-candidate.sql',import.meta.url),'utf8');
 return names.map(name=>{
  const start=source.indexOf('create function tw_identity.'+name+'('),end=source.indexOf('$$;',start);
  assert.ok(start>=0&&end>start,name);
  return source.slice(start,end+3);
 }).join('\n');
}
const [org,group,dest,applicant,staff,other,submission,draft,reservation,object,attachment,slot]=Array.from({length:12},()=>randomUUID());
const body=Buffer.from('local private document'),hash=createHash('sha256').update(body).digest('hex');
const asActor=id=>query('update fixture set actor=$1',[id]);
const charge=()=>value('select tw_identity.destination_charged_bytes($1)::int v',[dest]);
const revision=()=>value('select revision v from tw_identity.data_submissions where id=$1',[draft]);
const remove=(id,rev,confirmed=true,doc=draft)=>value('select tw_identity.request_attachment_removal($1,$2,$3,$4) v',[doc,id,rev,confirmed]);
const target=async()=>parseDownloadTarget(await value('select tw_identity.service_attachment_read_target($1,$2) v',[submission,attachment]),submission,attachment);
async function allocate(doc,id,key,state){
 await query("insert into tw_identity.attachment_reservations(id,submission_id,org_id,group_id,applicant_id,destination_id,object_id,slot_id,expected_bytes,expected_sha256) values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)",[id,doc,org,group,applicant,dest,key,slot,body.length,hash]);
 if(state)await query("insert into tw_identity.attachment_transfer_attempts values($1,$2,'v1')",[id,state]);
}
try{
 await db.exec(`
 create schema tw_identity;
 create table fixture(actor uuid,staff uuid,org_id uuid,group_id uuid);
 create function tw_identity.actor() returns uuid language sql stable as $$ select actor from public.fixture $$;
 create function tw_identity.data_staff_role(uuid,uuid,uuid) returns text language sql stable as $$
  select 'Processor'::text from public.fixture where org_id=$1 and group_id=$2 and staff=$3 $$;
 create function tw_identity.require_attachment_planning() returns void language plpgsql as $$ begin return; end $$;
 create function tw_identity.my_attachment_status(uuid) returns jsonb language sql as $$ select '{}'::jsonb $$;
 create table tw_identity.organizations(id uuid);
 create table tw_identity.groups(id uuid,org_id uuid);
 create table tw_identity.data_intake_gate(singleton boolean,attachment_cleanup_enabled boolean,attachment_downloads_enabled boolean);
 insert into tw_identity.data_intake_gate values(true,true,true);
 create table tw_identity.data_submissions(id uuid primary key,applicant_id uuid,org_id uuid,group_id uuid,status text,revision int default 1,rule_version int default 1,updated_at timestamptz);
 create table tw_identity.attachment_destinations(id uuid,mode text,enabled boolean,verified_at timestamptz);
 create table tw_identity.attachment_rule_versions(org_id uuid,group_id uuid,rule_version int,destination_id uuid);
 create table tw_identity.attachment_reservations(id uuid primary key,submission_id uuid,org_id uuid,group_id uuid,applicant_id uuid,destination_id uuid,object_id uuid,slot_id uuid,expected_bytes bigint,expected_sha256 text,expected_mime text default 'text/plain',rule_version int default 1,expires_at timestamptz default now()-interval '1 hour',released_at timestamptz,cleanup_key uuid,cleanup_requested_at timestamptz,release_reason text);
 create table tw_identity.approval_output_reservations(destination_id uuid,expected_bytes bigint,released_at timestamptz);
 create table tw_identity.attachment_transfer_attempts(reservation_id uuid,state text,generation text);
 create table tw_identity.committed_attachments(id uuid,reservation_id uuid);
 create table tw_identity.audit(actor_id uuid,org_id uuid,event text,target_id uuid);
 `+functions('d2-attachment-download','attachment_read_scope','service_attachment_read_target')
   +functions('d2-attachment-cleanup','request_attachment_removal','attachment_cleanup_target','finish_attachment_cleanup')
   +functions('d2-output-staging','destination_charged_bytes'));
 await query('insert into fixture values($1,$2,$3,$4)',[applicant,staff,org,group]);
 await query('insert into tw_identity.organizations values($1)',[org]);
 await query('insert into tw_identity.groups values($1,$2)',[group,org]);
 await query("insert into tw_identity.data_submissions(id,applicant_id,org_id,group_id,status) values($1,$2,$3,$4,'submitted'),($5,$2,$3,$4,'draft')",[submission,applicant,org,group,draft]);
 await query("insert into tw_identity.attachment_destinations values($1,'talaworks_managed',true,now())",[dest]);
 await query('insert into tw_identity.attachment_rule_versions values($1,$2,1,$3)',[org,group,dest]);
 await allocate(submission,reservation,object,'committed');
 await query('insert into tw_identity.committed_attachments values($1,$2)',[attachment,reservation]);
 await query('insert into tw_identity.approval_output_reservations values($1,7,null)',[dest]);
 let reads=0,revoke=false;
 const store={destinationId:dest,reader(ref){
  assert.deepEqual(ref,{objectId:object,generation:'v1'});
  return {async *read(){reads++;yield body;if(revoke)await query('update fixture set staff=null');}};
 }};
 const read=()=>readCommittedAttachment(target,()=>store,new AbortController().signal);
 assert.deepEqual((await read()).bytes,body);
 await assert.rejects(remove(reservation,1,true,submission),/Access denied/);
 await asActor(other);
 await assert.rejects(read(),/ATTACHMENT_READ_UNAVAILABLE/);
 await asActor(staff);
 assert.deepEqual((await read()).bytes,body);
 revoke=true;
 await assert.rejects(read(),/ATTACHMENT_READ_UNAVAILABLE/);
 await assert.rejects(read(),/ATTACHMENT_READ_UNAVAILABLE/);
 assert.equal(reads,3);
 await asActor(applicant);
 await query('update tw_identity.data_intake_gate set attachment_downloads_enabled=false');
 await assert.rejects(read(),/ATTACHMENT_READ_UNAVAILABLE/);
 assert.equal(reads,3);
 console.log('PASS owner and staff reads, mid-read revocation, unrelated actor, closed gate and submitted removal denial');

 const base=body.length+7,unused=randomUUID(),uncertain=randomUUID(),stored=randomUUID(),storedKey=randomUUID();
 assert.equal(await charge(),base);
 await allocate(draft,unused,randomUUID(),null);
 await allocate(draft,uncertain,randomUUID(),'claimed');
 await allocate(draft,stored,storedKey,'committed');
 await asActor(other);
 await assert.rejects(remove(stored,1),/Access denied/);
 await asActor(applicant);
 await assert.rejects(remove(stored,1,false),/Confirmation required/);
 await assert.rejects(remove(uncertain,1),/Uncertain write/);
 assert.equal(await charge(),base+3*body.length);
 await remove(unused,1);
 assert.equal(await charge(),base+2*body.length);
 await assert.rejects(remove(stored,1),/Revision conflict/);
 await remove(stored,2);
 assert.equal(await revision(),3);
 assert.equal(await charge(),base+2*body.length);
 console.log('PASS unclaimed cancellation, stale revision, denied removal and pending bytes retained');

 const repo={
  target:id=>value('select tw_identity.attachment_cleanup_target($1) v',[id]),
  finish:t=>query('select tw_identity.finish_attachment_cleanup($1,$2,$3,$4)',[t.reservationId,t.cleanupKey,t.objectId,t.generation])
 };
 const pending=await repo.target(stored);
 await assert.rejects(repo.finish({...pending,generation:'other'}),/evidence mismatch/);
 const name='fixture/'+dest+'/'+storedKey;
 let present=true,unfinished=true,deletes=0,listed=0;
 const http=async(input,init)=>{
  const method=new URL(input).pathname.split('/').at(-1);
  if(method==='b2_authorize_account')return Response.json({accountId:'account',authorizationToken:'fixture',apiInfo:{storageApi:{
   apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',
   allowed:{buckets:[{id:'bucket123'}],namePrefix:'fixture/'+dest+'/',capabilities:['listFiles','deleteFiles','listBuckets']}}}});
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:'bucket123',bucketType:'allPrivate'}]});
  const request=JSON.parse(init.body);
  if(method==='b2_list_file_versions'){
   listed++;assert.equal(request.prefix,name);
   return Response.json({files:present?[{bucketId:'bucket123',fileName:name,fileId:'v1',action:'upload'}]:[],nextFileName:null,nextFileId:null});
  }
  if(method==='b2_list_unfinished_large_files')return Response.json({files:unfinished?[{fileName:name}]:[],nextFileId:null});
  if(method==='b2_delete_file_version'){
   assert.deepEqual(request,{fileName:name,fileId:'v1'});
   deletes++;present=false;
   throw Error('simulated lost reply');
  }
  throw Error('unexpected operation');
 };
 const storage=createB2RemovalStore({destinationId:dest,bucketId:'bucket123',keyId:'fixture-key',applicationKey:'fixture-secret',prefix:'fixture/'},http);
 const reconcile=()=>reconcileAttachmentRemoval(stored,repo,()=>storage);
 await assert.rejects(reconcile(),/ATTACHMENT_CLEANUP_UNCONFIRMED/);
 assert.equal(deletes,0);
 unfinished=false;
 await assert.rejects(reconcile(),/ATTACHMENT_CLEANUP_UNCONFIRMED/);
 assert.equal(deletes,1);
 assert.equal(await charge(),base+2*body.length);
 assert.equal(await revision(),3);
 const previous=listed;
 // A later independent check observes complete absence without repeating deletion.
 assert.deepEqual(await reconcile(),{status:'released'});
 assert.equal(listed-previous,2);
 assert.equal(deletes,1);
 await repo.finish(pending);
 await assert.rejects(reconcile(),/ATTACHMENT_CLEANUP_UNCONFIRMED/);
 assert.equal(deletes,1);
 assert.equal(await revision(),4);
 assert.equal(await charge(),base+body.length);
 assert.equal(await value("select count(*)::int v from tw_identity.audit where event='attachment_cleanup_completed'"),1);
 console.log('PASS wrong generation, unfinished upload, lost deletion reply, verified absence and exactly one release with unrelated charges preserved');

 // Reuse the disposable schema for the user-session cancellation contract.
 // Extract only the predicate, cancellation and status bodies. Deployment
 // guards, role grants and the migration itself are outside this simulation.
 const source=readFileSync(new URL('../docs/sql/hosted-cancellation-only-13d20d.sql',import.meta.url),'utf8');
 const predicate=source.indexOf('CREATE FUNCTION tw_identity.unclaimed_file_reservation_v3(');
 const grantsStart=source.indexOf('REVOKE ALL ON FUNCTION',predicate);
 const cancel=source.indexOf('CREATE OR REPLACE FUNCTION tw_identity.request_attachment_removal(');
 const page=source.indexOf('CREATE OR REPLACE FUNCTION tw_identity.my_attachment_page(');
 assert.ok(predicate>=0&&predicate<grantsStart&&grantsStart<cancel&&cancel<page);
 await db.exec(`
 alter table tw_identity.attachment_reservations add column created_at timestamptz default now();
 alter table tw_identity.data_intake_gate add column attachment_reservations_enabled boolean default true,
  add column attachment_transfers_enabled boolean default true;
 alter table tw_identity.attachment_rule_versions add column mode text, add column slots jsonb;
 alter table tw_identity.approval_output_reservations add column id uuid,add column object_id uuid,
  add column attempt_id uuid,add column generation text,add column committed_at timestamptz,
  add column cleanup_requested_at timestamptz,add column cleanup_key uuid;
 create table tw_identity.storage_attempts_v2(object_id uuid,applicant_reservation_id uuid,output_reservation_id uuid);
 create table tw_identity.multipart_upload_sessions(like tw_identity.storage_attempts_v2);
 create table tw_identity.intake_rule_versions(org_id uuid,group_id uuid,version integer);
 create table tw_identity.group_attachment_plans(org_id uuid,group_id uuid,mode text,destination_id uuid,slots jsonb);
 create function tw_identity.destination_accepts_new_files(uuid) returns boolean language sql as $$ select false $$;
 create function tw_identity.native_applicant_eligible(uuid,uuid) returns boolean language sql as $$ select true $$;
 drop function tw_identity.my_attachment_status(uuid);
 `+source.slice(predicate,grantsStart)+source.slice(cancel,page));
 await query('update tw_identity.attachment_rule_versions set slots=$1::jsonb',[JSON.stringify([
  {slotId:slot,label:'Document',minFiles:1,maxFiles:null,maxBytes:null,allowedMimeTypes:['text/plain']}
 ])]);
 const status=async()=>projectAttachmentStatus(await value('select tw_identity.my_attachment_status($1) v',[draft]),draft);
 const neverStarted=randomUUID(),attempt=randomUUID(),partial=randomUUID(),partialObject=randomUUID();
 await allocate(draft,neverStarted,randomUUID(),null);
 await allocate(draft,attempt,randomUUID(),null);
 await allocate(draft,partial,partialObject,null);
 await query('insert into tw_identity.storage_attempts_v2(applicant_reservation_id) values($1)',[attempt]);
 await query('insert into tw_identity.multipart_upload_sessions(object_id) values($1)',[partialObject]);
 const before=await status(),held=await charge();
 assert.equal(before.canUpload,false);
 assert.deepEqual(before.items.filter(x=>x.canRemove).map(x=>x.reservationId),[neverStarted]);
 await asActor(other);
 await assert.rejects(status(),/Access denied/);
 await assert.rejects(remove(neverStarted,4),/Access denied/);
 await asActor(applicant);
 await assert.rejects(remove(neverStarted,3),/Revision conflict/);
 for(const id of [uncertain,attempt,partial])await assert.rejects(remove(id,4),/Attempted file/);
 assert.equal(await charge(),held);
 const after=projectAttachmentStatus(await remove(neverStarted,4),draft);
 assert.equal(after.revision,5);
 assert.equal(after.items.some(x=>x.reservationId===neverStarted),false);
 assert.deepEqual(after,await status());
 assert.deepEqual(await remove(neverStarted,5),after);
 assert.equal(await charge(),held-body.length);
 assert.equal(await revision(),5);
 console.log('PASS closed destination, caller-only status, unclaimed cancellation and retained legacy, ledger and multipart holds');
}finally{await db.close();}
