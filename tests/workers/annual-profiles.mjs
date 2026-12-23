import {attachmentRecovery} from './attachment-recovery.mjs';
import {userFileRoundtrip} from './user-file-roundtrip.mjs';
import assert from 'node:assert/strict';
import {resolve} from 'node:path';
import {nativeSession} from '../fixtures/native-session.ts';
import {buildDestinationManifest} from '../../src/storage/destination-manifest.ts';

function storageBindings(destinationId,staff){
 const managed=[{destinationId,accountId:'account',bucketId:'bucket',prefix:'fixture/',keyId:'key',applicationKey:'synthetic-fixture-only'}];
 const reviews=['GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING','STORAGE_ROUTES',
  'RECEIPT_LOOKUP','APPLICANT_PAGES','RECEIVED_PAGES','REPEAT_STATUS'];
 return {
  ...Object.fromEntries(reviews.map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true'])),
  TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:'false',TALAWORKS_WORKER_PROBE_REVIEWED:'false',
  TALAWORKS_USER_STORAGE_RELEASE:'user-session-v1',TALAWORKS_USER_STORAGE_INTEGRATION_REVIEWED:'true',
  TALAWORKS_CANONICAL_INTENT_KEY:'22'.repeat(32),TALAWORKS_USER_STORAGE_PROOF_KEY:'33'.repeat(32),
  TALAWORKS_CANONICAL_STORAGE_REVIEW:JSON.stringify({enabled:true,reviewed:true,fileLifecycle:true,
   multipart:false,staffPages:staff,staffTransfers:staff,staffMultipart:false,releasedDownloads:staff,releasedPages:staff}),
  TALAWORKS_CANONICAL_MANAGED_DESTINATIONS:JSON.stringify(managed),TALAWORKS_CANONICAL_BYOS_DESTINATIONS:'[]',
  TALAWORKS_CANONICAL_DESTINATION_MANIFEST:JSON.stringify(buildDestinationManifest(managed,[]))
 };
}

export async function checkAnnualProfiles(Miniflare,bindings){
 const root=process.env.WORKERS_TEST_DIR;
 const base='https://talaworks-api.ceintelly.com/api/v1';
 const org='30000000-0000-4000-8000-000000000001';
 const headers={origin:bindings.FRONTEND_ORIGIN,authorization:'Bearer synthetic.fixture.access-token',
  'cf-connecting-ip':'192.0.2.2','x-talaworks-contract':'2026-11-30.v1'};
 const combined='annual-storage-review.mjs';
 const destinationId='30000000-0000-4000-8000-000000000002';
 const principalId='30000000-0000-4000-8000-000000000003';
 const sessionId='30000000-0000-4000-8000-000000000004';
 const submissionId='30000000-0000-4000-8000-000000000005';
 const unknownId='30000000-0000-4000-8000-000000000006';
 for(const [file,annual,storage,patch,staff=false] of [
  ['worker.mjs',false,false,{}],['annual-review.mjs',true,false,{}],
  [combined,true,false,{TALAWORKS_USER_STORAGE_RELEASE:'off'}],
  [combined,true,false,{TALAWORKS_USER_STORAGE_INTEGRATION_REVIEWED:'false'}],
  [combined,true,false,{TALAWORKS_CANONICAL_DESTINATION_MANIFEST:'[]'}],
  [combined,true,false,{TALAWORKS_MACHINE_PASSWORD:'synthetic'}],
  [combined,true,true,{}],
  [combined,true,true,{},true],
  [combined,true,true,{TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'false'}]
 ]){
  const calls=[];
  const config={...bindings,...storageBindings(destinationId,staff),...patch};
  let roundtrip,recovery;
  const mf=new Miniflare({
   modules:true,modulesRoot:root,scriptPath:resolve(root,file),compatibilityDate:'2026-07-30',
   compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
   bindings:{TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',
    TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'true',...config},
   ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12373',simple:{limit:20,period:60}},
    TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:'12374',simple:{limit:20,period:60}}},
   outboundService:async req=>{
    if(recovery)return recovery.respond(req);
    const url=new URL(req.url);
    const approval=roundtrip?.approval;
    if(approval&&req.headers.get('authorization')===approval.applicant.headers.authorization){
     assert.equal(url.origin,bindings.SUPABASE_URL);
     assert.ok(approval.released);
     const {principalId,sessionId}=approval.applicant;
     if(url.pathname==='/auth/v1/user')return Response.json({id:principalId,email:'applicant@fixture.invalid',email_confirmed_at:'2026-01-01'});
     if(url.pathname==='/rest/v1/rpc/tw_c2_session')return Response.json(nativeSession(principalId,sessionId));
     if(url.pathname==='/rest/v1/rpc/tw_d2_acknowledge_output')return approval.acknowledge(req);
    }
    if(roundtrip&&(url.origin!==bindings.SUPABASE_URL||url.pathname.startsWith('/rest/v1/rpc/tw_user_storage_')))return roundtrip.respond(req);
    calls.push(url.pathname);
    assert.equal(url.origin,bindings.SUPABASE_URL);
    if(url.pathname==='/auth/v1/user')return Response.json({id:principalId,email:'owner@fixture.invalid',email_confirmed_at:'2026-01-01'});
    if(url.pathname==='/rest/v1/rpc/tw_c2_session')return Response.json(nativeSession(principalId,sessionId));
    // No authorized destination. Neither operation may proceed to a provider.
    if(url.pathname==='/rest/v1/rpc/tw_user_storage_resolve_scope')return Response.json([]);
    assert.equal(url.pathname,'/rest/v1/rpc/tw_c2_annual_payment_status');
    return Response.json({organizationId:org,currency:'PHP',checkoutAvailable:true});
   }
  });
  try{
   const discovery=await mf.dispatchFetch(base+'/capabilities',{headers});
   assert.equal(discovery.status,200);
   const {capabilities}=await discovery.json();
   for(const key of ['attachmentTransfer','attachmentDownload','fileLifecycle'])assert.equal(capabilities[key],storage,file+' '+key);
   for(const key of ['attachmentPlanning','receiptLookup','applicantPages','receivedPages','repeatStatus'])assert.equal(capabilities[key],true,key);
   for(const key of ['approvalRulePublication','attachmentMultipart','staffOutputMultipart','approvalOutputDownloads','approvalOutputManagement'])assert.equal(capabilities[key],false,key);
   for(const key of ['staffOutputPages','staffOutputTransfers','releasedOutputPages'])assert.equal(capabilities[key],staff,key);
   assert.deepEqual(calls.splice(0),['/auth/v1/user']);
   const submission=base+'/data-submissions/'+submissionId;
   const receiptUrl=submission+'/output-acknowledgment';
   const options=await mf.dispatchFetch(receiptUrl,{method:'OPTIONS',headers:{origin:headers.origin,
    'access-control-request-method':'POST','access-control-request-headers':'authorization, content-type, x-talaworks-contract'}});
   assert.equal(options.status,staff?204:503);
   if(!staff){
    const denied=await mf.dispatchFetch(receiptUrl,{method:'POST',headers:{...headers,'content-type':'application/json','content-length':'2'},body:'{}'});
    assert.equal(denied.status,503,file);
   }
   assert.deepEqual(calls,[]);
   for(const [path,method] of [['/attachment-reservations/'+unknownId+'/transfer','POST'],['/submitted-attachments/'+unknownId+'/download','GET']]){
    const url=submission+path;
    const preflight=await mf.dispatchFetch(url,{method:'OPTIONS',headers:{origin:headers.origin,'access-control-request-method':method}});
    assert.equal(preflight.status,storage?204:503);
    const init=method==='POST'?{method,headers:{...headers,'content-type':'application/octet-stream','content-length':'3','x-talaworks-draft-revision':'1'},body:new Uint8Array([1,2,3])}:{headers};
    const result=await mf.dispatchFetch(url,init);
    assert.equal(result.status,503,file+' '+method);
    assert.equal(result.headers.get('cache-control'),'no-store');
    assert.deepEqual(await result.json(),{error:'SERVICE_UNAVAILABLE'});
    const verify=['/auth/v1/user','/rest/v1/rpc/tw_c2_session'];
    assert.deepEqual(calls.splice(0),storage?[...verify,...verify,'/rest/v1/rpc/tw_user_storage_resolve_scope']:[]);
   }
   if(storage){
    recovery=attachmentRecovery(config,{submissionId,principalId,sessionId},headers);
    await recovery.check(mf,submission,staff);
    recovery=undefined;
    roundtrip=userFileRoundtrip(config,{submissionId,principalId,sessionId},headers,staff);
    await roundtrip.check(mf,submission);
    roundtrip=undefined;
    assert.ok(calls.splice(0).every(path=>['/auth/v1/user','/rest/v1/rpc/tw_c2_session'].includes(path)));
   }
   const webhook=base+'/webhooks/paymongo';
   assert.equal((await mf.dispatchFetch(webhook)).status,annual?405:503);
   assert.equal((await mf.dispatchFetch(webhook,{method:'POST'})).status,503);
   assert.deepEqual(calls,[]);
   const path=base+'/organizations/'+org;
   const status=await mf.dispatchFetch(path+'/annual-payment',{headers});
   assert.equal(status.status,200);
   assert.deepEqual(await status.json(),{organizationId:org,currency:'PHP'});
   const checkout=await mf.dispatchFetch(path+'/annual-checkout',{method:'POST',headers:{...headers,'content-type':'application/json'},body:'{}'});
   assert.equal(checkout.status,503);
   assert.deepEqual(calls,['/auth/v1/user','/rest/v1/rpc/tw_c2_annual_payment_status',...(patch.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED==='false'?[]:['/auth/v1/user'])]);
  }finally{await mf.dispose();}
 }
 console.log('PASS annual webhook isolation, read-only billing, storage gates, interrupted upload recovery, applicant and staff uploads, release, verified download and applicant confirmation');
}
