import test from 'node:test';
import assert from 'node:assert/strict';
import {createB2RemovalStore} from '../src/storage/b2-private-store.ts';
const destinationId='20000000-0000-4000-8000-000000000001',objectId='10000000-0000-4000-8000-000000000001';
const name='fixture/'+destinationId+'/'+objectId,generation='4_z_fixture';
const target={reservationId:objectId,cleanupKey:objectId,destinationId,objectId,generation};
function fixture(mode:string){
 let present=mode!=='already_absent',deletes=0,lists=0;
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input)),method=u.pathname.split('/').at(-1);
  assert.equal(init?.redirect,'manual');
  if(method==='b2_authorize_account')return Response.json({accountId:'account',authorizationToken:'token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:'bucket123'}],namePrefix:'fixture/'+destinationId+'/',capabilities:['listFiles','deleteFiles','listBuckets',...(mode==='broad_key'?['writeFiles']:[])]}}}});
  const body=JSON.parse(String(init?.body));
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:'bucket123',bucketType:mode==='public'?'allPublic':'allPrivate'}]});
  if(method==='b2_list_file_versions'){
   lists++;assert.equal(body.prefix,name);assert.equal(body.bucketId,'bucket123');
   const file={bucketId:'bucket123',fileName:name,fileId:generation,action:'upload'};
   return Response.json({files:present?(mode==='other_generation'?[file,{...file,fileId:'other'}]:[file]):[],nextFileName:mode==='paginated'?name:null,nextFileId:mode==='paginated'?generation:null});
  }
  if(method==='b2_list_unfinished_large_files'){
   assert.equal(body.namePrefix,name);
   return Response.json({files:mode==='unfinished'?[{fileName:name}]:[],nextFileId:null});
  }
  if(method==='b2_delete_file_version'){
   deletes++;assert.deepEqual(body,{fileName:name,fileId:generation});
   if(mode==='refused')return Response.json({code:'access_denied'},{status:403});
   if(mode!=='still_present')present=false;
   if(mode==='lost_response')throw Error('network');
   return Response.json({fileName:name,fileId:generation});
  }
  throw Error('unexpected endpoint');
 };
 return {store:createB2RemovalStore({destinationId,bucketId:'bucket123',keyId:'fixture-key',applicationKey:'fixture-secret',prefix:'fixture/'},http),counts:()=>({deletes,lists})};
}
test('known version deletion and previously absent object require complete re-list',async()=>{
 for(const mode of ['normal','already_absent']){
  const f=fixture(mode);
  assert.equal(await f.store.removeAndVerifyAbsent(target,new AbortController().signal),'verified_absent');
  assert.deepEqual(f.counts(),{deletes:mode==='normal'?1:0,lists:2});
 }
});
test('unexpected versions, unfinished uploads, broad key, public bucket and pagination never delete',async()=>{
 for(const mode of ['other_generation','unfinished','broad_key','public','paginated']){
  const f=fixture(mode);assert.equal(await f.store.removeAndVerifyAbsent(target,new AbortController().signal),'unknown');assert.equal(f.counts().deletes,0);
 }
});
test('failed, ambiguous or ineffective deletion remains unconfirmed',async()=>{
 for(const mode of ['refused','lost_response','still_present']){
  const f=fixture(mode);assert.equal(await f.store.removeAndVerifyAbsent(target,new AbortController().signal),'unknown');assert.equal(f.counts().deletes,1);
 }
});
