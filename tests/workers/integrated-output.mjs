import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {generateKeyPair,exportJWK,SignJWT} from 'jose';
import {resolve} from 'node:path';
import {createRequire} from 'node:module';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json');
const {Miniflare}=require('miniflare');
const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const subject=uid(1),machineSession=uid(2),principal=uid(3),actorSession=uid(4),submissionId=uid(5),destinationId=uid(6),reservationId=uid(7),slotId=uid(8),attachmentId=uid(9),objectId=uid(10),attemptId=uid(11),draftId=uid(12),applicant=uid(13),applicantSession=uid(14);
const origin='https://example.supabase.co',staffToken='fixture-staff-token-000000000000',applicantToken='fixture-applicant-token-000000000000',generation='fixture-output-generation',mime='text/plain';
const data=Buffer.alloc(10*1024*1024,65),size=data.length,sha256=createHash('sha256').update(data).digest('hex'),sha1=createHash('sha1').update(data).digest('hex');
const store={destinationId,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'fixture-transfer-key',applicationKey:'synthetic-transfer-secret-123'};
const name=store.prefix+destinationId+'/'+objectId,fingerprint=createHash('sha256').update(JSON.stringify(['b2-native-v4',destinationId,store.accountId,store.bucketId,store.prefix+destinationId+'/'])).digest('hex'),manifest=[{destinationId,mode:'byos',fingerprint}];
const cfg={review:{enabled:true,reviewed:true,fileLifecycle:true,staffPages:true,staffTransfers:true,releasedPages:true,releasedDownloads:true},machine:{reviewed:true,issuanceReviewed:true,url:origin,publishableKey:'sb_publishable_fixture',purpose:'transfer',subject,email:'transfer@example.invalid',password:'x'.repeat(40)},byos:[store]};
const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
const {privateKey,publicKey}=await generateKeyPair('ES256'),jwk={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
const events=[],tokens=new Set();
const extraApplicants=new Map([['fixture-applicant-two-000000000000',{id:uid(20),sid:uid(21)}],['fixture-applicant-three-000000000000',{id:uid(22),sid:uid(23)}]]);
let pageStress=false,oversizePage=false,holdReads=null,heldReads=0,holdPages=null,heldPages=0;
const longMime='application/vnd.openxmlformats-officedocument.wordprocessingml.document';
const allMimes=['application/pdf','image/png','image/jpeg','image/webp',longMime,'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain'];
// Stress JSON escaping as well as UTF-8; the existing label parser accepts
// these non-NUL characters. Fixtures are parser-valid, not real user data.
const labels=['\u0001'.repeat(80),'界'.repeat(80),'😀'.repeat(40),'\\'.repeat(80),'\"'.repeat(80)];
const bigSlots=Array.from({length:5},(_,n)=>({slotId:uid(100+n),label:labels[n],minFiles:1,maxFiles:20,maxBytes:10485760,allowedMimeTypes:allMimes}));
const slotCounts=bigSlots.map(s=>({slotId:s.slotId,activeCount:20,committedCount:20}));
const bigRows=Array.from({length:100},(_,n)=>({reservationId:uid(1000+n),slotId:bigSlots[n%5].slotId,bytes:10485760,mime:longMime,status:'committed',canRemove:false}));
const bigStaff={summary:{submissionId,caseRevision:8,draftId,revision:2,policy:'required_files',released:true,activeCount:100,blockingCount:0,outputRequirementsMet:true,canReviewRelease:false,slotCounts},slots:bigSlots,allowedCommands:[],items:bigRows,nextCursor:bigRows.at(-1).reservationId};
const bigReleased={submissionId,items:bigRows.map((r,n)=>({attachmentId:uid(2000+n),slotId:r.slotId,label:labels[0],bytes:r.bytes,mime:r.mime,available:true})),nextCursor:uid(2099)};
const bigSubmitted={...bigReleased,items:bigReleased.items.map(({available,...r})=>r)};
const bigDraft={summary:{submissionId,revision:2,ruleVersion:2147483646,activeCount:100,blockingCount:0,canUpload:true,allocationWithinQuota:true,attachmentRequirementsMet:true,slotCounts},slots:bigSlots,cleanupAvailable:true,items:bigRows.map((r,n)=>({...r,attachmentId:uid(2000+n),expiresAt:Number.MAX_SAFE_INTEGER})),nextCursor:bigRows.at(-1).reservationId};
let issuance=0,created=false,reserved=false,claimed=false,stored=false,recorded=false,committed=false,released=false,revision=null,caseRevision=7,malformed=false,changed=false,readCount=0;
const expiresAt=Date.now()+300000;
const reserve={expectedRevision:1,slotId,idempotencyKey:uid(15),bytes:size,mime,sha256};
const reservation={reservationId,submissionId,draftId,slotId,expiresAt,bytes:size,mime};
const receipt={attachmentId,submissionId,draftId,slotId,revision:2,bytes:size,mime};
const slots=[{slotId,label:'Approval document',minFiles:1,maxFiles:1,maxBytes:10485760,allowedMimeTypes:[mime]}];
function staffPage(after,limit){
 const activeCount=reserved?1:0,committedCount=committed?1:0,blockingCount=activeCount-committedCount;
 const row={reservationId,slotId,bytes:size,mime,status:committed?'committed':'reserved',canRemove:!released};
 return {summary:{submissionId,caseRevision,draftId:created?draftId:null,revision,policy:'required_files',released,activeCount,blockingCount,outputRequirementsMet:committed,canReviewRelease:committed&&!released,slotCounts:[{slotId,activeCount,committedCount}]},slots,allowedCommands:released?[]:!created?['create']:committed?['approve_release']:reserved?[]:['reserve','take_over'],items:reserved&&after===null?[row]:[],nextCursor:null};
}
const outboundService=async req=>{
 const u=new URL(req.url),op=u.pathname.split('/').at(-1),auth=req.headers.get('authorization');events.push(op);
 if(u.origin===origin){
  if(op==='user'||op==='tw_c2_session'){
   const extra=extraApplicants.get(auth?.slice(7));
   assert.ok(extra||['Bearer '+staffToken,'Bearer '+applicantToken].includes(auth));
   const staff=auth==='Bearer '+staffToken,id=extra?.id??(staff?principal:applicant),sid=extra?.sid??(staff?actorSession:applicantSession);
   if(op==='user')return Response.json({id,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01',is_anonymous:false});
   return Response.json({principal:{principalId:id},session:{principalId:id,sessionId:sid,authMethod:'native_tala'},identities:[{}]});
  }
  if(op==='token'){
   assert.equal(auth,null);assert.equal(u.search,'?grant_type=password');assert.deepEqual(await req.json(),{email:'transfer@example.invalid',password:'x'.repeat(40)});
   const now=Math.floor(Date.now()/1000),token=await new SignJWT({iss:origin+'/auth/v1',aud:'authenticated',role:'tw_attachment_http_transfer',sub:subject,session_id:machineSession,is_anonymous:false,iat:now,exp:now+240,jti:'fixture-'+(++issuance)}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
   tokens.add('Bearer '+token);return Response.json({access_token:token,refresh_token:'fixture-refresh-'+issuance,token_type:'bearer',user:{id:subject}});
  }
  if(op==='jwks.json'){assert.equal(auth,null);return Response.json({keys:[jwk]});}
  const a=await req.json();
  if(op==='tw_d2_my_attachment_page'||op==='tw_d2_submitted_attachment_page'){
   assert.equal(auth,'Bearer '+applicantToken);assert.equal(a.p_submission,submissionId);assert.equal(a.p_limit,100);assert.equal(a.p_after,null);
   if(op==='tw_d2_my_attachment_page'){assert.equal(a.p_revision,2);return Response.json(bigDraft);}
   if(holdPages){heldPages++;await holdPages;}
   return Response.json(bigSubmitted);
  }
  assert.ok(tokens.has(auth));assert.deepEqual(a.p_manifest,manifest);assert.equal(a.p_submission,submissionId);
  const denial=()=>Response.json({code:'42501'},{status:403});
  if(op.startsWith('tw_attachment_http_released_output_')){
   assert.ok(a.p_actor===applicant&&a.p_session===applicantSession||[...extraApplicants.values()].some(x=>x.id===a.p_actor&&x.sid===a.p_session));
   if(!released)return denial();
   if(op.endsWith('_page')){
    if(pageStress){assert.equal(a.p_limit,100);assert.equal(a.p_after,null);if(oversizePage)return Response.json({...bigReleased,extra:'x'.repeat(131073)});return Response.json(bigReleased);}
    assert.equal(a.p_limit,1);assert.ok(a.p_after===null||a.p_after===attachmentId);
    return Response.json({submissionId,items:a.p_after===null?[{attachmentId,slotId,label:'Approval document',bytes:size,mime,available:true}]:[],nextCursor:null});
   }
   assert.equal(op,'tw_attachment_http_released_output_target');assert.equal(a.p_attachment,attachmentId);
   return Response.json({submissionId,attachmentId,destinationId,objectId,generation:changed&&readCount>0?'changed-generation':generation,bytes:size,sha256,mime});
  }
  if(op!=='tw_attachment_http_output_record_stored'){
   if(a.p_actor!==principal||a.p_session!==actorSession)return denial();
  }
  if(op==='tw_attachment_http_staff_output_page'){
   if(a.p_case_revision!==caseRevision||(!a.p_discover&&a.p_revision!==revision))return denial();
   assert.equal(a.p_discover,a.p_revision===null);if(pageStress){assert.equal(a.p_limit,100);assert.equal(a.p_after,null);return Response.json(bigStaff);}assert.equal(a.p_limit,1);
   const page=staffPage(a.p_after,a.p_limit);
   if(malformed)page.summary.generation=generation;
   return Response.json(page);
  }
  if(op==='tw_attachment_http_staff_output_command'){
   if(a.p_case_revision!==caseRevision)return denial();
   const c=a.p_command;
   if(c.kind==='create'){
    assert.equal(created,false);assert.deepEqual(c,{kind:'create',caseRevision:7});
    created=true;revision=1;
   }else{
    assert.equal(c.kind,'approve_release');assert.deepEqual(c,{kind:'approve_release',draftId,caseRevision:7,revision:2,reason:'Reviewed output',confirm:true});
    assert.ok(committed&&!released);released=true;caseRevision=8;
   }
   return Response.json({kind:c.kind,submissionId,draftId,caseRevision,revision,released});
  }
  assert.equal(a.p_draft,draftId);
  if(op==='tw_attachment_http_output_reserve'){
   assert.ok(created&&!reserved);assert.equal(a.p_revision,1);assert.equal(a.p_slot,slotId);assert.equal(a.p_key,reserve.idempotencyKey);assert.equal(a.p_bytes,size);assert.equal(a.p_sha256,sha256);reserved=true;return Response.json(reservation);
  }
  if(op==='tw_attachment_http_output_claim'){
   assert.ok(reserved&&!claimed);assert.equal(a.p_revision,1);assert.equal(a.p_res,reservationId);claimed=true;
   return Response.json({reservationId,submissionId,draftId,slotId,destinationId,objectId,attemptId,draftRevision:1,expectedBytes:size,expectedSha256:sha256,expectedMime:mime,allowedMimeTypes:[mime],expiresAt});
  }
  if(op==='tw_attachment_http_output_record_stored'){
   assert.ok(stored&&!recorded);assert.equal(Object.hasOwn(a,'p_actor'),false);assert.equal(a.p_generation,generation);recorded=true;return Response.json(true);
  }
  assert.equal(op,'tw_attachment_http_output_commit_verified');assert.ok(recorded&&stored&&!committed);assert.equal(a.p_revision,1);assert.equal(a.p_generation,generation);assert.equal(a.p_sha256,sha256);committed=true;revision=2;return Response.json(receipt);
 }
 if(op==='b2_authorize_account'){
  assert.equal(auth,'Basic '+Buffer.from(store.keyId+':'+store.applicationKey).toString('base64'));
  return Response.json({accountId:store.accountId,authorizationToken:'transfer-provider-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:store.bucketId}],namePrefix:store.prefix+destinationId+'/',capabilities:['listFiles','readFiles','writeFiles','listBuckets']}}}});
 }
 if(op==='b2_list_buckets')return Response.json({buckets:[{bucketId:store.bucketId,bucketType:'allPrivate'}]});
 if(op==='b2_get_upload_url'){
  assert.ok(claimed&&!stored);assert.equal(auth,'transfer-provider-token');
  return Response.json({bucketId:store.bucketId,authorizationToken:'fixture-upload-token',uploadUrl:'https://pod-fixture.backblaze.com/b2api/v4/b2_upload_file/'+store.bucketId+'/fixture'});
 }
 if(u.hostname==='pod-fixture.backblaze.com'){
  assert.equal(auth,'fixture-upload-token');assert.equal(decodeURIComponent(req.headers.get('x-bz-file-name')),name);assert.equal(req.headers.get('x-bz-content-sha1'),sha1);
  assert.deepEqual(Buffer.from(await req.arrayBuffer()),data);stored=true;return Response.json({bucketId:store.bucketId,fileName:name,contentLength:size,contentSha1:sha1,action:'upload',fileId:generation});
 }
 assert.equal(op,'b2_download_file_by_id');assert.ok(recorded&&stored);assert.equal(auth,'transfer-provider-token');assert.equal(u.searchParams.get('fileId'),generation);readCount++;
 if(holdReads){heldReads++;await holdReads;}
 return new Response(data,{headers:{'X-Bz-File-Id':generation,'X-Bz-File-Name':name,'Content-Length':String(size)}});
};
const common={modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'integrated-storage-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',outboundService,ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:'12361',simple:{limit:50,period:60}}}};
const base='https://talaworks-api.ceintelly.com/api/v1/data-submissions/'+submissionId,staff=base+'/staff-output-pages',command=base+'/staff-output-commands',route=base+'/output-drafts/'+draftId+'/output-reservations',page=base+'/approval-output-pages?limit=1',download=base+'/approval-outputs/'+attachmentId+'/download';
const make=(review,patch={},withLimiter=true)=>new Miniflare({...common,ratelimits:withLimiter?common.ratelimits:{},bindings:{...flags,...patch,INTEGRATED_STORAGE_FIXTURE:JSON.stringify({...cfg,review})}});
const runtime=make(cfg.review);
const run=(runtime,url,token=staffToken,method='GET',headers={},body)=>runtime.dispatchFetch(url,{method,headers:{authorization:'Bearer '+token,origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1',...headers},...(body===undefined?{}:{body})});
const ok=async(r,status=200)=>{const body=await r.text();assert.equal(r.status,status,body);return JSON.parse(body);};
// Consume each concurrent response inside its own continuation, rather
// than retaining unread Miniflare response bodies until all have arrived.
const observe=(promise,consume)=>{const result=promise.then(consume);void result.catch(()=>{});return result;};
const verifiedDownload=async response=>{
 if(response.status!==200)assert.fail('download status '+response.status+': '+await response.text());
 assert.equal(response.headers.get('content-length'),String(size));
 const bytes=Buffer.from(await response.arrayBuffer());
 assert.equal(bytes.length,size);
 assert.equal(createHash('sha256').update(bytes).digest('hex'),sha256);
};
const post=(url,body)=>run(runtime,url,staffToken,'POST',{'content-type':'application/json'},JSON.stringify(body));
try{
 const discovery=await ok(await run(runtime,'https://talaworks-api.ceintelly.com/api/v1/capabilities',applicantToken));
 assert.equal(discovery.contractVersion,'2026-11-30.v1');
 for(const k of ['attachmentPlanning','fileLifecycle','attachmentTransfer','attachmentDownload','attachmentPages','draftAttachmentPages','staffOutputPages','staffOutputTransfers','releasedOutputPages'])assert.equal(discovery.capabilities[k],true,k);
 for(const k of ['approvalOutputManagement','approvalOutputDownloads','attachmentMultipart','staffOutputMultipart'])assert.equal(discovery.capabilities[k],false,k);
 let n=events.length;
 let r=await run(runtime,staff+'?caseRevision=7&limit=1',applicantToken);
 assert.equal(r.status,503);assert.equal(events.slice(n).some(x=>x.startsWith('b2_')),false);
 n=events.length;r=await run(runtime,download,applicantToken);assert.equal(r.status,403);assert.equal(events.slice(n).some(x=>x.startsWith('b2_')),false);
 r=await run(runtime,page,applicantToken);assert.equal(r.status,503);
 assert.deepEqual(await ok(await run(runtime,staff+'?caseRevision=7&limit=1')),staffPage(null,1));
 assert.deepEqual(await ok(await post(command,{caseRevision:7,command:{kind:'create',caseRevision:7}})),{kind:'create',submissionId,draftId,caseRevision:7,revision:1,released:false});
 assert.deepEqual(await ok(await post(route,reserve),201),reservation);
 assert.deepEqual(await ok(await run(runtime,route+'/'+reservationId+'/transfer',staffToken,'POST',{'content-type':'application/octet-stream','content-length':String(size),'x-talaworks-draft-revision':'1'},data)),receipt);
 assert.deepEqual(await ok(await run(runtime,staff+'?caseRevision=7&revision=2&limit=1')),staffPage(null,1));
 assert.deepEqual(await ok(await run(runtime,staff+'?caseRevision=7&revision=2&limit=1&after='+reservationId)),staffPage(reservationId,1));
 malformed=true;r=await run(runtime,staff+'?caseRevision=7&revision=2&limit=1');assert.equal(r.status,503);assert.deepEqual(await r.json(),{error:'SERVICE_UNAVAILABLE'});malformed=false;
 n=events.length;r=await post(command,{caseRevision:7,command:{kind:'approve_release',draftId,caseRevision:7,revision:2,reason:'Reviewed output',confirm:false}});assert.equal(r.status,400);assert.equal(events.slice(n).includes('tw_attachment_http_staff_output_command'),false);
 assert.deepEqual(await ok(await post(command,{caseRevision:7,command:{kind:'approve_release',draftId,caseRevision:7,revision:2,reason:'Reviewed output',confirm:true}})),{kind:'approve_release',submissionId,draftId,caseRevision:8,revision:2,released:true});
 assert.deepEqual(await ok(await run(runtime,staff+'?caseRevision=8&revision=2&limit=1')),staffPage(null,1));
 assert.deepEqual(await ok(await run(runtime,page,applicantToken)),{submissionId,items:[{attachmentId,slotId,label:'Approval document',bytes:size,mime,available:true}],nextCursor:null});
 assert.deepEqual(await ok(await run(runtime,page+'&after='+attachmentId,applicantToken)),{submissionId,items:[],nextCursor:null});
 readCount=0;r=await run(runtime,download,applicantToken);assert.equal(r.status,200);assert.equal(r.headers.get('content-length'),String(size));assert.equal(r.headers.get('content-disposition'),'attachment');assert.equal(r.headers.get('x-talaworks-verified-length'),null);assert.equal(r.headers.get('cache-control'),'private, no-store');assert.deepEqual(Buffer.from(await r.arrayBuffer()),data);
 changed=true;readCount=0;r=await run(runtime,download,applicantToken);assert.equal(r.status,403);assert.deepEqual(await r.json(),{error:'ATTACHMENT_READ_UNAVAILABLE'});changed=false;
 for(const path of [base+'/approval-outputs',base+'/output-management',base+'/submitted-attachments']){n=events.length;r=await run(runtime,path);assert.equal(r.status,503);assert.equal(events.length,n);}

 // Full 100-row page and five-slot projections, including escaping expansion.
 pageStress=true;
 const pageCases=[[staff+'?caseRevision=8&revision=2&limit=100',staffToken,bigStaff,'staff'],[base+'/approval-output-pages?limit=100',applicantToken,bigReleased,'released'],[base+'/submitted-attachment-pages?limit=100',applicantToken,bigSubmitted,'submitted'],[base+'/draft-attachment-pages?revision=2&limit=100',applicantToken,bigDraft,'draft']];
 assert.ok(Buffer.byteLength(JSON.stringify(bigReleased))>65536);
 for(const [url,token,expected,label] of pageCases){
  const started=performance.now(),response=await run(runtime,url,token);assert.equal(response.status,200,await response.clone().text());
  const body=await response.text();assert.deepEqual(JSON.parse(body),expected);
  // JSON uses the decoded payload contract; the final transport may compress
  // or stream it and omit Content-Length. Binary downloads remain strict.
  const length=response.headers.get('content-length');
  if(length!==null&&!response.headers.has('content-encoding'))assert.equal(Number(length),Buffer.byteLength(body));
  console.log('MAXIMUM PAGE: '+label+' '+Buffer.byteLength(body)+' bytes '+Math.round(performance.now()-started)+' ms');
 }
 oversizePage=true;r=await run(runtime,base+'/approval-output-pages?limit=100',applicantToken);assert.equal(r.status,503);assert.deepEqual(await r.json(),{error:'SERVICE_UNAVAILABLE'});oversizePage=false;pageStress=false;
 // Hold provider reads to make overlap deterministic. The same isolate
 // must admit two distinct actors and deny a duplicate and third actor
 // before any additional provider read. No production data or network.
 let release;holdReads=new Promise(resolve=>{release=resolve;});heldReads=0;
 const started=performance.now(),pending=[applicantToken,'fixture-applicant-two-000000000000'].map(token=>observe(run(runtime,download,token),verifiedDownload));
 try{
  const until=Date.now()+8000;while(heldReads<2&&Date.now()<until)await new Promise(resolve=>setTimeout(resolve,10));
  assert.equal(heldReads,2,'two independent reads must reach the provider concurrently');
  n=events.length;
  for(const token of [applicantToken,'fixture-applicant-three-000000000000']){
   const denied=await run(runtime,download,token);assert.equal(denied.status,429,await denied.clone().text());assert.deepEqual(await denied.json(),{error:'TRY_AGAIN_LATER'});
  }
  assert.equal(events.slice(n).some(x=>x.startsWith('b2_')||x==='tw_attachment_http_released_output_target'),false);
 }catch(e){
  release();holdReads=null;
  const results=await Promise.allSettled(pending);
  console.error('CONCURRENT MAXIMUM DOWNLOADS contention failure',JSON.stringify({heldReads,results:results.map(x=>x.status)}));
  throw e;
 }finally{release();holdReads=null;}
 await Promise.all(pending);
 r=await run(runtime,download,'fixture-applicant-three-000000000000');assert.equal(r.status,200);assert.equal(createHash('sha256').update(Buffer.from(await r.arrayBuffer())).digest('hex'),sha256);
 console.log('CONCURRENT MAXIMUM DOWNLOADS: 2 admitted, same actor and third denied, slot reused; '+Math.round(performance.now()-started)+' ms total (local synthetic elapsed time, not isolate memory)');

 // Prove the total in-flight ceiling with real bridge requests, not only
 // heavy operations. Hold the caller-authorized RPC, then verify the ninth
 // request is rejected before Auth/RPC dispatch and a slot is reusable.
 let releasePages;holdPages=new Promise(resolve=>{releasePages=resolve;});heldPages=0;
 const pageUrl=base+'/submitted-attachment-pages?limit=100';
 const queued=Array.from({length:8},()=>observe(run(runtime,pageUrl,applicantToken),async response=>assert.deepEqual(await ok(response),bigSubmitted)));
 try{
  const until=Date.now()+8000;while(heldPages<8&&Date.now()<until)await new Promise(resolve=>setTimeout(resolve,10));
  assert.equal(heldPages,8,'eight requests must reach the held caller RPC');
  n=events.length;
  const rejected=await run(runtime,pageUrl,applicantToken);
  assert.equal(rejected.status,429,await rejected.clone().text());assert.deepEqual(await rejected.json(),{error:'TRY_AGAIN_LATER'});assert.equal(events.length,n);
 }catch(e){
  releasePages();holdPages=null;
  const results=await Promise.allSettled(queued);
  console.error('CONCURRENT JSON ADMISSION contention failure',JSON.stringify({heldPages,results:results.map(x=>x.status)}));
  throw e;
 }finally{releasePages();holdPages=null;}
 await Promise.all(queued);
 assert.deepEqual(await ok(await run(runtime,pageUrl,applicantToken)),bigSubmitted);
 console.log('CONCURRENT JSON ADMISSION: 8 admitted, ninth denied before Auth/RPC, slot reused');
 assert.equal(events.filter(x=>x==='b2_get_upload_url').length,1);assert.equal(events.filter(x=>x==='tw_attachment_http_output_commit_verified').length,1);assert.ok(events.indexOf('tw_attachment_http_output_record_stored')<events.indexOf('b2_download_file_by_id'));
}finally{await runtime.dispose();}
for(const review of [{...cfg.review,staffPages:false,staffTransfers:false},{...cfg.review,releasedDownloads:false}]){
 const disabled=make(review);try{
  const caps=(await ok(await run(disabled,'https://talaworks-api.ceintelly.com/api/v1/capabilities'))).capabilities;
  assert.equal(caps.staffOutputPages,review.staffPages);assert.equal(caps.staffOutputTransfers,review.staffTransfers);assert.equal(caps.releasedOutputPages,review.releasedDownloads);assert.equal(caps.approvalOutputDownloads,false);
  const n=events.length;
  for(const url of review.staffPages?[page,download]:[staff+'?caseRevision=7&limit=1',route]){const r=await run(disabled,url);assert.equal(r.status,503);}
  assert.equal(events.length,n);
 }finally{await disabled.dispose();}
}
for(const [patch,withLimiter] of [[{TALAWORKS_WORKER_STORAGE_ROUTES_REVIEWED:'false'},true],[{TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED:'false'},true],[{},false]]){
 const disabled=make(cfg.review,patch,withLimiter);
 try{
  const caps=(await ok(await run(disabled,'https://talaworks-api.ceintelly.com/api/v1/capabilities'))).capabilities;
  for(const k of ['fileLifecycle','attachmentTransfer','attachmentDownload','attachmentPages','draftAttachmentPages','staffOutputPages','staffOutputTransfers','releasedOutputPages','approvalOutputDownloads'])assert.equal(caps[k],false,k);
  const n=events.length;assert.equal((await run(disabled,staff+'?caseRevision=7&limit=1')).status,503);assert.equal(events.length,n);
 }finally{await disabled.dispose();}
}
console.log('INTEGRATED STAFF AND RELEASED OUTPUT: complete lifecycle and capability denial passed');
console.log('CONSOLIDATED STORAGE CAPABILITIES: enabled, disabled, dependency and missing limiter checks passed');
