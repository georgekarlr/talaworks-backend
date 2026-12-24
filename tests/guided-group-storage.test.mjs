import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHash,createHmac,randomBytes,randomUUID} from 'node:crypto';
import {guidedStorage} from '../src/workers/guided-group-storage.mjs';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';

const org=randomUUID(),grp=randomUUID(),dst=randomUUID(),session=randomUUID(),actor=randomUUID();
const setup={org,grp,revision:1,action:'check'};
const enable={...setup,action:'enable',confirm:true,amount:10000000,slots:[{label:'Proof'}]};
function fixture(problem=''){
 const env={FRONTEND_ORIGIN:'https://app.test',SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
  TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED:'true',TALAWORKS_GROUP_STORAGE_RELEASE:'guided-v1',
  TALAWORKS_USER_STORAGE_PROOF_KEY:randomBytes(32).toString('hex'),TALAWORKS_B2_APPLICATION_KEY:'K'.repeat(32),
  TALAWORKS_B2_KEY_ID:'id',TALAWORKS_B2_BUCKET_PIN:createHash('sha256').update('account:bucket:talaworks-production').digest('hex'),
  TALAWORKS_STORAGE_RATE_LIMITER:{limit:async()=>({success:true})}};
 const ops=[],prefix='org-'+org+'/',bucketId='bucket',accountId='account';
 const fingerprint=destinationFingerprint('talaworks_managed',{destinationId:dst,prefix,accountId,bucketId});
 const http=async(url,init)=>{
  const method=new URL(url).pathname.split('/').pop();assert.equal(init.redirect,'manual');
  if(method==='tw_group_storage_setup'){
   assert(!init.body.includes(env.TALAWORKS_B2_APPLICATION_KEY));
   const {p_body,p_mac}=JSON.parse(init.body),p=JSON.parse(p_body);
   assert.equal(createHmac('sha256',Buffer.from(env.TALAWORKS_USER_STORAGE_PROOF_KEY,'hex')).update('group-setup-v1\n'+p_body).digest('hex'),p_mac);
   assert.equal(p.actor,actor);assert.equal(p.session,session);ops.push(p.op);
   if(problem==='denied')return Response.json({code:'42501'},{status:403});
   if(p.op==='prepare')return Response.json({org,grp,dst,accountId,bucketId,availableBytes:'20000000'});
   if(p.op==='trial')return Response.json({checked:true});
   if(p.op==='route'||p.op==='discover')return Response.json({available:true,org,dst,accountId,bucketId,fingerprint:problem==='changed'?'x':fingerprint});
   assert.equal(p.op,'activate');assert.equal(p.dst,dst);assert.equal(p.fingerprint,fingerprint);
   return Response.json({organizationId:org,groupId:grp,mode:'talaworks_managed',destinationId:dst,revision:2});
  }
  ops.push(method);
  if(method==='b2_authorize_account')return Response.json({accountId,authorizationToken:'ok',apiInfo:{storageApi:{apiUrl:'https://api004.backblazeb2.com',downloadUrl:'https://f004.backblazeb2.com',allowed:{namePrefix:null,buckets:[{id:bucketId}],capabilities:['listFiles','readFiles','writeFiles','listBuckets','deleteFiles']}}}});
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId,accountId,bucketName:'talaworks-production',bucketType:problem==='public'?'allPublic':'allPrivate'}]});
  const payload=JSON.parse(init.body);assert.equal(payload.prefix??payload.namePrefix,prefix+dst+'/');
  assert(['b2_list_file_versions','b2_list_unfinished_large_files'].includes(method));
  return Response.json({files:problem==='occupied'&&ops.includes('trial')?[{}]:[],nextFileId:null,nextFileName:null});
 };
 const api=guidedStorage(env,{fetch:async()=>new Response('base')},config=>{
  assert.equal(JSON.parse(config.TALAWORKS_CANONICAL_DESTINATION_MANIFEST)[0].fingerprint,fingerprint);
  return {fetch:async()=>new Response('scoped')};
 },http);
 const run=(cmd,path='/api/v1/group-storage-setup')=>api.fetch(new Request('https://talaworks-api.ceintelly.com'+path,{
   method:cmd?'POST':'GET',headers:{origin:env.FRONTEND_ORIGIN,'cf-connecting-ip':'127.0.0.1','content-type':'application/json','x-talaworks-contract':'2026-11-30.v1',
    authorization:'Bearer test.'+Buffer.from(JSON.stringify({sub:actor,session_id:session})).toString('base64url')+'.signature'},body:cmd?JSON.stringify(cmd):undefined}));
 return {run,ops};
}
test('check never enables or discloses bucket metadata and activation verifies twice',async()=>{
 const a=fixture();assert.deepEqual(await (await a.run(setup)).json(),{organizationId:org,groupId:grp,revision:1,availableBytes:'20000000',checked:true});
 assert.equal(a.ops.at(-1),'trial');
 const b=fixture();assert.equal((await b.run(enable)).status,200);assert.equal(b.ops.at(-1),'activate');
 assert.equal(b.ops.filter(op=>op==='b2_list_file_versions').length,2);
});
test('only a confirmed owner command for the checked group can allocate space',async()=>{
 for(const [issue,cmd,status] of [['denied',enable,403],['public',enable,503],['occupied',enable,503],['',{...enable,amount:22000000},409],
   ['',{...enable,dst},400],['',{...enable,confirm:false},400]]){
  const f=fixture(issue);assert.equal((await f.run(cmd)).status,status);assert(!f.ops.includes('activate'));
 }
});
test('ordinary API is preserved and a mismatched group manifest never reaches the adapter',async()=>{
 const path='/api/v1/organizations/'+org+'/group-directory/'+grp+'/file-intake-control';
 assert.equal(await (await fixture().run(null,'/api/v1/organizations')).text(),'base');
 assert.equal(await (await fixture().run(null,path)).text(),'scoped');
 assert.equal((await fixture('changed').run(null,path)).status,503);
});
