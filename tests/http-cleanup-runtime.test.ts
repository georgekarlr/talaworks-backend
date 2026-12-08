import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPair,exportJWK,SignJWT} from 'jose';
import {createHttpCleanupRuntime,type HttpCleanupRuntimeConfig} from '../src/storage/http-cleanup-runtime.ts';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';
import {planMultipart} from '../src/storage/multipart-contract.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const subject=uid(1),session=uid(2),destinationId=uid(3),reservationId=uid(4),cleanupKey=uid(5),objectId=uid(6),attempt=uid(7),multipartSession=uid(8);
const origin='https://example.supabase.co',providerId='fixture-generation',sha256='b'.repeat(64);
const single={destinationId,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'single-key',applicationKey:'synthetic-single-secret-123'};
const multipart={...single,keyId:'multipart-key',applicationKey:'synthetic-multipart-secret-123'};
const config:HttpCleanupRuntimeConfig={review:{enabled:true,reviewed:true,applicant:true,output:true,multipart:true},machine:{reviewed:true,issuanceReviewed:true,url:origin,publishableKey:'sb_publishable_fixture',purpose:'cleanup',subject,email:'cleanup@example.invalid',password:'x'.repeat(40)},mode:'talaworks_managed',single,multipart,transferInventory:{subject:uid(99),keyIds:['transfer-key']}};
const fingerprint=destinationFingerprint('talaworks_managed',single),name=single.prefix+destinationId+'/'+objectId;
const g=planMultipart(5000001),target={...g,destinationId,sessionId:multipartSession,objectId,sha256,expiresAt:1};
const sig=()=>new AbortController().signal;
async function fixture(domain:'applicant'|'output'|'multipart',fault=''){
 const {privateKey,publicKey}=await generateKeyPair('ES256'),key={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
 const calls:string[]=[];let present=true,issued=0,state='delete',released=false,lost=false,credential='';
 const work=()=>({action:state,cleanupKey,cleanupKind:'delete',providerId,transferAttemptId:attempt,mode:'talaworks_managed',fingerprint,target});
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input)),method=u.pathname.split('/').at(-1)!;
  calls.push(method);const headers=new Headers(init?.headers);
  if(u.origin===origin){
   if(method==='token'){
    issued++;const now=Math.floor(Date.now()/1000),token=await new SignJWT({iss:origin+'/auth/v1',aud:'authenticated',role:'tw_attachment_http_cleanup',sub:subject,session_id:session,is_anonymous:false,iat:now,exp:now+240}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
    return Response.json({access_token:token,refresh_token:'fixture-refresh-'+issued,token_type:'bearer',user:{id:subject}});
   }
   if(method==='jwks.json')return Response.json({keys:[key]});
   const a=JSON.parse(String(init?.body));assert.equal(a.p_destination,destinationId);assert.equal(a.p_fingerprint,fingerprint);assert.equal(a.p_mode,'talaworks_managed');assert.equal(Object.hasOwn(a,'p_actor'),false);
   if(fault==='denied')return Response.json({code:'42501'},{status:403});
   if(domain!=='multipart'){
    if(method==='tw_attachment_http_cleanup_'+domain+'_target')return Response.json({reservationId,cleanupKey,destinationId,objectId,generation:providerId});
    assert.equal(method,'tw_attachment_http_cleanup_'+domain+'_finish');assert.equal(present,false);assert.equal(a.p_generation,providerId);assert.equal(a.p_key,cleanupKey);released=true;return Response.json(true);
   }
   if(method==='tw_attachment_http_multipart_cleanup_begin'){
    const w=work();if(state==='delete')state='verify_absence';return Response.json(w);
   }
   if(method==='tw_attachment_http_multipart_cleanup_absent'){assert.equal(present,false);assert.equal(a.p_key,cleanupKey);state='confirmed';return Response.json(work());}
   assert.equal(method,'tw_attachment_http_multipart_release_capacity');assert.equal(state,'confirmed');released=true;
   if(fault==='lost-release'&&!lost){lost=true;throw Error('uncertain');}
   return Response.json({sessionId:multipartSession,bytes:g.bytes,released:true,revision:4});
  }
  if(method==='b2_authorize_account'){
   const selected=domain==='multipart'?multipart:single;credential=headers.get('authorization')??'';
   assert.equal(credential,'Basic '+Buffer.from(selected.keyId+':'+selected.applicationKey).toString('base64'));
   return Response.json({accountId:single.accountId,authorizationToken:'fixture-provider-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:single.bucketId}],namePrefix:single.prefix+destinationId+'/',capabilities:['listFiles','deleteFiles','listBuckets',...(domain==='multipart'||fault==='broad-key'?['writeFiles']:[])]}}}});
  }
  const a=JSON.parse(String(init?.body));
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:single.bucketId,bucketType:fault==='public'?'allPublic':'allPrivate'}]});
  if(method==='b2_list_unfinished_large_files')return Response.json({files:[],nextFileId:null});
  if(method==='b2_list_file_versions'){
   assert.equal(a.prefix,name);
   const file={accountId:single.accountId,bucketId:single.bucketId,fileName:name,fileId:providerId,action:'upload',contentLength:g.bytes,contentType:'application/octet-stream',contentSha1:'none',fileInfo:{tw_session_id:multipartSession,tw_sha256:sha256}};
   return Response.json({files:present?[file]:[],nextFileId:null,nextFileName:null});
  }
  assert.equal(method,'b2_delete_file_version');assert.deepEqual(a,{fileName:name,fileId:providerId});present=false;
  if(fault==='lost-delete'&&!lost){lost=true;throw Error('uncertain');}
  return Response.json({fileName:name,fileId:providerId});
 };
 return {http,calls,released:()=>released,issued:()=>issued};
}
test('default off and credential/physical isolation fail before network',()=>{
 const no:typeof fetch=async()=>{throw Error('network');};
 assert.equal(createHttpCleanupRuntime({review:{}},no),null);
 for(const c of [
  {...config,review:{enabled:false,applicant:true}},
  {...config,review:{...config.review,reviewed:false}},
  {...config,machine:{...config.machine!,purpose:'transfer' as const}},
  {...config,transferInventory:{subject,keyIds:[]}},
  {...config,transferInventory:{subject:uid(99),keyIds:[single.keyId]}},
  {...config,multipart:{...multipart,keyId:single.keyId}},
  {...config,multipart:{...multipart,applicationKey:single.applicationKey}},
  {...config,multipart:{...multipart,prefix:'foreign/'}},
  {...config,multipart:undefined}
 ])assert.throws(()=>createHttpCleanupRuntime(c,no));
});
test('single applicant and output cleanup use only exact cleanup RPC and narrow provider credential',async()=>{
 for(const domain of ['applicant','output'] as const){
  const f=await fixture(domain),r=createHttpCleanupRuntime(config,f.http)!;
  assert.deepEqual(await r[domain]!(reservationId,sig()),{status:'released'});assert.equal(f.released(),true);
  const ops=f.calls.filter(x=>x.startsWith('tw_'));assert.deepEqual(ops,['tw_attachment_http_cleanup_'+domain+'_target','tw_attachment_http_cleanup_'+domain+'_finish']);
  assert.equal(f.calls.filter(x=>x==='b2_delete_file_version').length,1);
  assert.ok(f.calls.indexOf(ops[0])<f.calls.indexOf('b2_authorize_account'));assert.ok(f.calls.lastIndexOf('b2_list_file_versions')<f.calls.indexOf(ops[1]));
 }
});
test('denied admission, broad cleanup key and public bucket never release',async()=>{
 for(const fault of ['denied','broad-key','public']){
  const f=await fixture('applicant',fault),r=createHttpCleanupRuntime(config,f.http)!;
  await assert.rejects(r.applicant!(reservationId,sig()));assert.equal(f.released(),false);assert.equal(f.calls.includes('b2_delete_file_version'),false);
  if(fault==='denied')assert.equal(f.calls.includes('b2_authorize_account'),false);
 }
});
test('lost multipart deletion uses verify-only on explicit new invocation',async()=>{
 const f=await fixture('multipart','lost-delete'),r=createHttpCleanupRuntime(config,f.http)!;
 await assert.rejects(r.multipart!(multipartSession,sig()));assert.equal(f.released(),false);
 assert.equal((await r.multipart!(multipartSession,sig())).status,'released');
 assert.equal(f.calls.filter(x=>x==='b2_delete_file_version').length,1);assert.equal(f.issued(),2);
 assert.deepEqual(f.calls.filter(x=>x.startsWith('tw_')),['tw_attachment_http_multipart_cleanup_begin','tw_attachment_http_multipart_cleanup_begin','tw_attachment_http_multipart_cleanup_absent','tw_attachment_http_multipart_release_capacity']);
});
test('lost release response replays confirmed receipt without provider I/O',async()=>{
 const f=await fixture('multipart','lost-release'),r=createHttpCleanupRuntime(config,f.http)!;
 await assert.rejects(r.multipart!(multipartSession,sig()));const n=f.calls.length;
 assert.equal((await r.multipart!(multipartSession,sig())).status,'released');
 assert.equal(f.calls.slice(n).some(x=>x.startsWith('b2_')),false);assert.equal(f.issued(),2);
});
test('per-runtime admission rejects concurrency, invalid id and disabled methods',async()=>{
 const f=await fixture('applicant'),r=createHttpCleanupRuntime({...config,review:{enabled:true,reviewed:true,applicant:true},multipart:undefined},f.http)!;
 assert.equal(r.output,undefined);assert.equal(r.multipart,undefined);assert.equal(Object.hasOwn(r,'transfer'),false);
 await assert.rejects(r.applicant!('bad-id',sig()));assert.equal(f.calls.length,0);
 const first=r.applicant!(reservationId,sig());await assert.rejects(r.applicant!(reservationId,sig()));assert.equal((await first).status,'released');
});
