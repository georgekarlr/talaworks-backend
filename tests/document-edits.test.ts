import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id,createHash,createHmac} from 'node:crypto';
import {documentEdits} from '../src/workers/document-edits.ts';

const origin='https://app.example.test';
const url='https://talaworks-api.ceintelly.com/api/v1/document-edit';
const actor=id(),session=id(),proof='ab'.repeat(32);
const env={FRONTEND_ORIGIN:origin,TALAWORKS_B2_KEY_ID:'test',TALAWORKS_B2_APPLICATION_KEY:'-'.repeat(24),
 TALAWORKS_OWNER_FILE_PROOF:proof,TALAWORKS_GROUP_STORAGE_RELEASE:'guided-v1',TALAWORKS_WORKER_API_REVIEWED:'true',
 TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',
 TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true',TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED:'true',
 TALAWORKS_B2_BUCKET_PIN:createHash('sha256').update('account:bucket:talaworks-production').digest('hex'),
 SUPABASE_URL:'https://fixture.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',
 TALAWORKS_STORAGE_RATE_LIMITER:{limit:async()=>({success:true})}};
const cmd={organizationId:id(),groupId:id(),submissionId:id(),attachmentId:id(),revision:4,action:'remove',confirm:true};
function req(changes={}){
 return new Request(url,{method:'POST',headers:{origin,'cf-connecting-ip':'192.0.2.3','content-type':'application/json',
  'x-talaworks-contract':'2026-11-30.v1',authorization:'Bearer test.'+Buffer.from(JSON.stringify({sub:actor,session_id:session})).toString('base64url')+'.test'},
  body:JSON.stringify({...cmd,...changes})});
}
test('clients cannot claim deletion, submit provider keys or skip confirmation',async()=>{
 let called=0;
 for(const extra of [{action:'finish'},{objectId:id()},{confirm:false},{digest:'aa'}]){
  const response=await documentEdits(req(extra),env as never,async()=>{called++;throw Error();});
  assert.equal(response.status,400);
 }
 assert.equal(called,0);
});
for(const mode of ['verified','wrong-generation','still-present','wrong-bucket','unfinished']){
 test('managed removal '+mode,async()=>{
  const target={objectId:id(),reservationId:id(),job:id(),generation:'version',accountId:'account',bucketId:mode==='wrong-bucket'?'other':'bucket',
   destinationId:id(),revision:5,digest:'a'.repeat(64),status:'pending'};
  const fileName='org-'+cmd.organizationId+'/'+target.destinationId+'/'+target.objectId;
  let deleted=0,confirmed=0,lists=0;
  const http:typeof fetch=async(input,init)=>{
   const endpoint=String(input).split('/').pop();
   assert.equal(init?.redirect,'manual');
   const data=JSON.parse(String(init?.body??'{}'));
   if(endpoint==='tw_document_edit_v1'){
    assert.equal(data.p_mac,createHmac('sha256',Buffer.from(proof,'hex')).update('application-document-v1\n'+data.p_body).digest('hex'));
    const p=JSON.parse(data.p_body);
    assert.equal(p.actor,actor);assert.equal(p.session,session);
    if(p.action==='remove')return Response.json(target);
    assert.equal(p.action,'finish');assert.equal(p.revision,5);assert.equal(p.digest,target.digest);
    assert.equal(lists,2);confirmed++;return Response.json({status:'released'});
   }
   if(endpoint==='b2_authorize_account')return Response.json({authorizationToken:'test',accountId:'account',apiInfo:{storageApi:{
    apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:'bucket'}],namePrefix:null,
    capabilities:['listBuckets','listFiles','readFiles','writeFiles','deleteFiles']}}}});
   if(endpoint==='b2_list_buckets')return Response.json({buckets:[{bucketId:'bucket',bucketType:'allPrivate',bucketName:'talaworks-production',accountId:'account'}]});
   if(endpoint==='b2_list_unfinished_large_files')return Response.json({files:mode==='unfinished'?[{}]:[],nextFileId:null});
   if(endpoint==='b2_list_file_versions'){
    lists++;assert.equal(data.prefix,fileName);
    return Response.json({nextFileName:null,nextFileId:null,files:deleted&&mode!=='still-present'?[]:[
     {fileName,bucketId:'bucket',action:'upload',fileId:mode==='wrong-generation'?'other':'version'}]});
   }
   assert.equal(endpoint,'b2_delete_file_version');assert.deepEqual(data,{fileName,fileId:'version'});
   deleted++;return Response.json(data);
  };
  const result=await documentEdits(req(),env as never,http);
  assert.equal(confirmed,Number(mode==='verified'));
  assert.equal(deleted,Number(['verified','still-present'].includes(mode)));
  if(mode==='wrong-bucket')assert.equal(result.status,503);
  else assert.deepEqual(await result.json(),{status:confirmed?'released':'pending'});
 });
}
