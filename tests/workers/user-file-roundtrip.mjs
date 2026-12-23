// Disposable user-session RPC and private object store for the combined Worker.
// All outbound requests are intercepted by Miniflare.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';

export function userFileRoundtrip(bindings,{submissionId,principalId,sessionId},headers){
 const [store]=JSON.parse(bindings.TALAWORKS_CANONICAL_MANAGED_DESTINATIONS);
 const manifest=JSON.parse(bindings.TALAWORKS_CANONICAL_DESTINATION_MANIFEST);
 const {destinationId,bucketId,accountId}=store;
 const id=n=>'40000000-0000-4000-8000-'+String(n).padStart(12,'0');
 const slotId=id(1),reservationId=id(2),attemptId=id(3),objectId=id(4),attachmentId=id(5);
 const data=Buffer.from('TalaWorks private transfer fixture\n');
 const size=data.length,mime='text/plain',generation='fixture-generation';
 const sha256=createHash('sha256').update(data).digest('hex');
 const sha1=createHash('sha1').update(data).digest('hex');
 const name=store.prefix+destinationId+'/'+objectId;
 const expiresAt=Date.now()+300000;
 const receipt={submissionId,attachmentId,slotId,revision:2,bytes:size,mime};
 let stage='new',stored,reads=0;
 const events=[];
 function advance(before,after){
  assert.equal(stage,before);
  stage=after;
 }
 async function respond(req){
  const u=new URL(req.url),op=u.pathname.split('/').at(-1);
  const auth=req.headers.get('authorization');
  events.push(op);
  if(u.origin===bindings.SUPABASE_URL){
   assert.equal(auth,headers.authorization);
   const {p_envelope,p_signature}=await req.json();
   assert.match(p_signature,/^[0-9a-f]{64}$/);
   const {actorId,sessionId:boundSession,payload}=JSON.parse(p_envelope);
   assert.equal(actorId,principalId);
   assert.equal(boundSession,sessionId);
   if(op==='tw_user_storage_resolve_scope'){
    assert.equal(payload.p_submission,submissionId);
    return Response.json(manifest);
   }
   assert.deepEqual(payload.p_manifest,manifest);
   switch(op){
    case 'tw_user_storage_reserve':
     advance('new','reserved');
     assert.equal(payload.p_sha256,sha256);
     return Response.json({reservationId,submissionId,slotId,expiresAt,bytes:size,mime});
    case 'tw_user_storage_receipt_v2':
     assert.equal(payload.p_res,reservationId);
     assert.equal(payload.p_sha256,sha256);
     return Response.json(stage==='published'?receipt:null);
    case 'tw_user_storage_claim_v2':
     advance('reserved','claimed');
     return Response.json({...manifest[0],reservationId,objectId,attemptId,slotId,draftRevision:1,caseRevision:1,
      transferKind:'single',partBytes:null,partCount:null,expectedBytes:size,expectedSha256:sha256,
      expectedMime:mime,allowedMimeTypes:[mime],expiresAt});
    case 'tw_user_storage_spend_v2':
     advance('claimed','spent');
     assert.equal(payload.p_attempt,attemptId);
     return Response.json(true);
    case 'tw_user_storage_observe_single_v2':
     advance('stored','observed');
     assert.equal(payload.p_generation,generation);
     return Response.json(true);
    case 'tw_user_storage_publish_single_v2':
     advance('observed','published');
     assert.equal(reads,1);
     assert.equal(payload.p_sha256,sha256);
     return Response.json(receipt);
    case 'tw_user_storage_read_target':
     assert.equal(stage,'published');
     assert.equal(payload.p_attachment,attachmentId);
     return Response.json({submissionId,attachmentId,destinationId,objectId,generation,bytes:size,sha256,mime});
    default:assert.fail('Unexpected storage RPC '+op);
   }
  }
  if(op==='b2_authorize_account'){
   assert.equal(auth,'Basic '+Buffer.from(store.keyId+':'+store.applicationKey).toString('base64'));
   return Response.json({accountId,authorizationToken:'fixture-token',apiInfo:{storageApi:{
    apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',
    allowed:{buckets:[{id:bucketId}],namePrefix:store.prefix+destinationId+'/',capabilities:['listBuckets','listFiles','readFiles','writeFiles']}
   }}});
  }
  if(u.hostname==='pod-fixture.backblaze.com'){
   advance('spent','stored');
   assert.equal(auth,'fixture-upload');
   assert.equal(decodeURIComponent(req.headers.get('x-bz-file-name')),name);
   stored=Buffer.from(await req.arrayBuffer());
   assert.deepEqual(stored,data);
   return Response.json({bucketId,fileName:name,contentLength:size,contentSha1:sha1,action:'upload',fileId:generation});
  }
  assert.equal(auth,'fixture-token');
  if(op==='b2_list_buckets')return Response.json({buckets:[{bucketId,bucketType:'allPrivate'}]});
  if(op==='b2_get_upload_url')return Response.json({bucketId,authorizationToken:'fixture-upload',
   uploadUrl:'https://pod-fixture.backblaze.com/b2api/v4/b2_upload_file/'+bucketId+'/fixture'});
  assert.equal(op,'b2_download_file_by_id');
  assert.equal(u.searchParams.get('fileId'),generation);
  reads++;
  return new Response(stored,{headers:{'X-Bz-File-Id':generation,'X-Bz-File-Name':name,'Content-Length':String(size)}});
 }
 async function check(mf,submission){
  const route=submission+'/attachment-reservations';
  const reserve=await mf.dispatchFetch(route,{method:'POST',headers:{...headers,'content-type':'application/json'},
   body:JSON.stringify({expectedRevision:1,slotId,idempotencyKey:id(6),bytes:size,mime,sha256})});
  assert.equal(reserve.status,201,events.join(','));
  assert.equal((await reserve.json()).reservationId,reservationId);
  // A repeated transfer must recover the original receipt without a second write.
  for(let i=0;i<2;i++){
   const result=await mf.dispatchFetch(route+'/'+reservationId+'/transfer',{method:'POST',body:data,headers:{
    ...headers,'content-type':'application/octet-stream','content-length':String(size),'x-talaworks-draft-revision':'1'}});
   assert.equal(result.status,200,events.join(','));
   assert.deepEqual(await result.json(),receipt);
  }
  assert.equal(events.filter(x=>x==='tw_user_storage_spend_v2').length,1);
  const download=await mf.dispatchFetch(submission+'/submitted-attachments/'+attachmentId+'/download',{headers});
  assert.equal(download.status,200,events.join(','));
  assert.equal(download.headers.get('content-disposition'),'attachment');
  assert.equal(download.headers.get('cache-control'),'private, no-store');
  assert.deepEqual(Buffer.from(await download.arrayBuffer()),data);
  assert.equal(reads,2);
  // A matching object reference and length cannot substitute for byte integrity.
  stored=Buffer.alloc(size,65);
  const corrupt=await mf.dispatchFetch(submission+'/submitted-attachments/'+attachmentId+'/download',{headers});
  assert.equal(corrupt.status,403);
  assert.deepEqual(await corrupt.json(),{error:'ATTACHMENT_READ_UNAVAILABLE'});
  assert.equal(corrupt.headers.get('content-disposition'),null);
  assert.equal(reads,3);
 }
 return {respond,check};
}
